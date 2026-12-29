// Tests for the #35 conflict policy (docs/concurrency.md).
// Run with the emulator: `npm run test:emulator` (see README).
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { after, before, beforeEach, describe, test } from 'node:test';

import {
  assertFails,
  assertSucceeds,
  initializeTestEnvironment,
} from '@firebase/rules-unit-testing';
import {
  collection, deleteField, doc, getDoc, getDocs, runTransaction, serverTimestamp, setDoc, updateDoc,
} from 'firebase/firestore';

import { addStats, seedStats } from './stats_helper.js';
import { doctorStatusChange, nurseTransfer } from './transfer_helper.js';

let env;

const as = (uid, role) => env.authenticatedContext(uid, { role }).firestore();
const patient = 'patients/HPT-000001';

// The patient starts at version 5, so there is room to go backwards too.
const statusChange = (version) => ({
  status: 'In Treatment', lastUpdated: serverTimestamp(), version,
});

before(async () => {
  env = await initializeTestEnvironment({
    projectId: 'demo-rules-test',
    firestore: { rules: readFileSync(new URL('../firestore.rules', import.meta.url), 'utf8') },
  });
});

after(() => env.cleanup());

beforeEach(async () => {
  await env.clearFirestore();
  await env.withSecurityRulesDisabled(async (ctx) => {
    const db = ctx.firestore();
    await setDoc(doc(db, patient), {
      patientId: 'HPT-000001', name: 'Test Patient', currentLocation: 'ward-a', status: 'Admitted', version: 5,
    });
    for (const id of ['ward-a', 'icu', 'er']) await setDoc(doc(db, `locations/${id}`), { name: id });
    await seedStats(db, [{ currentLocation: 'ward-a', status: 'Admitted' }]);
    await setDoc(doc(db, 'users/nurse1'), { displayName: 'Nora Nurse', role: 'nurse' });
    await setDoc(doc(db, 'users/nurse2'), { displayName: 'Ned Nurse', role: 'nurse' });
  });
});

describe('every change raises the version by exactly one', () => {
  test('doctor: next version is accepted', async () => {
    await assertSucceeds(doctorStatusChange(as('doctor1', 'doctor'), patient, statusChange(6)));
  });

  test('nurse: next version is accepted', async () => {
    await assertSucceeds(nurseTransfer(as('nurse1', 'nurse'), patient, { version: 6 }));
  });

  for (const [what, version] of [
    ['a skipped version', 99],
    ['the same version (a stale screen)', 5],
    ['an older version', 2],
    ['a text version', '6'],
    ['no version', deleteField()],
  ]) {
    test(`doctor: ${what} is rejected`, async () => {
      await assertFails(doctorStatusChange(as('doctor1', 'doctor'), patient, statusChange(version)));
    });
    test(`nurse: ${what} is rejected`, async () => {
      await assertFails(nurseTransfer(as('nurse1', 'nurse'), patient, { version }));
    });
  }

  test('doctor: leaving the version unchanged is rejected', async () => {
    const { version, ...withoutVersion } = statusChange(6);
    await assertFails(doctorStatusChange(as('doctor1', 'doctor'), patient, withoutVersion));
  });

  // The JavaScript SDK always sends 6.0 as the whole number 6, so this test
  // writes through the REST API, where a decimal can be sent on purpose.
  test('doctor: a decimal version (6.0) is rejected', async () => {
    const statusCode = await restStatusChange({ doubleValue: 6.0 });
    assert.equal(statusCode, 403);
    let stored;
    await env.withSecurityRulesDisabled(async (ctx) => {
      stored = (await getDoc(doc(ctx.firestore(), patient))).data();
    });
    assert.equal(stored.version, 5);
  });

  // Proves the REST request itself is correct: the same write with the whole
  // number 6 is accepted. Without this, the test above could pass because of
  // a broken request rather than because of the rule.
  test('doctor: the same REST write with version 6 is accepted', async () => {
    assert.equal(await restStatusChange({ integerValue: '6' }), 200);
  });
});

// A doctor's status change sent to the emulator's REST API as doctor1.
// The emulator accepts unsigned ID tokens, like the ones the test library uses.
async function restStatusChange(version) {
  const { host, port } = env.emulators.firestore;
  const encode = (o) => Buffer.from(JSON.stringify(o)).toString('base64url');
  const now = Math.floor(Date.now() / 1000);
  const token = [
    encode({ alg: 'none', typ: 'JWT' }),
    encode({
      iss: 'https://securetoken.google.com/demo-rules-test',
      aud: 'demo-rules-test',
      iat: now,
      exp: now + 3600,
      auth_time: now,
      sub: 'doctor1',
      user_id: 'doctor1',
      role: 'doctor',
      firebase: { sign_in_provider: 'custom', identities: {} },
    }),
    '',
  ].join('.');
  const name = `projects/demo-rules-test/databases/(default)/documents/${patient}`;
  const response = await fetch(
    `http://${host}:${port}/v1/projects/demo-rules-test/databases/(default)/documents:commit`,
    {
      method: 'POST',
      headers: { 'Content-Type': 'application/json', Authorization: `Bearer ${token}` },
      body: JSON.stringify({
        writes: [{
          update: { name, fields: { status: { stringValue: 'In Treatment' }, version } },
          updateMask: { fieldPaths: ['status', 'version'] },
          updateTransforms: [{ fieldPath: 'lastUpdated', setToServerValue: 'REQUEST_TIME' }],
        }, {
          // The totals (#92): Admitted -1, In Treatment +1, in the same commit.
          update: {
            name: 'projects/demo-rules-test/databases/(default)/documents/stats/hospital',
            fields: {
              lastChange: {
                mapValue: {
                  fields: { patientId: { stringValue: 'HPT-000001' }, version },
                },
              },
            },
          },
          updateMask: { fieldPaths: ['lastChange'] },
          updateTransforms: [
            { fieldPath: 'byStatus.Admitted', increment: { integerValue: '-1' } },
            { fieldPath: 'byStatus.`In Treatment`', increment: { integerValue: '1' } },
          ],
        }],
      }),
    },
  );
  return response.status;
}

describe('two devices at the same moment', () => {
  class Conflict extends Error {}

  // Makes both devices read the patient before either of them writes.
  // If one device fails before it gets here, the other would wait forever
  // and hang the whole suite, so the wait gives up after 5 seconds.
  function bothHaveRead() {
    let waiting = 0;
    let open;
    const gate = new Promise((resolve) => { open = resolve; });
    return () => {
      if (++waiting === 2) open();
      let timer;
      const giveUp = new Promise((_, reject) => {
        timer = setTimeout(
          () => reject(new Error('the other device never read the patient')),
          5000,
        );
      });
      return Promise.race([gate, giveUp]).finally(() => clearTimeout(timer));
    };
  }

  // The app's transaction (FirestorePatientRepository), in JavaScript. The
  // rules reject the second device, because its version is out of date. The
  // app then runs the transaction once more, and its version check stops it.
  const run = async (db, meet, writes) => {
    let first = true;
    const attempt = () => runTransaction(db, async (tx) => {
      const data = (await tx.get(doc(db, patient))).data();
      if (first) {
        first = false;
        await meet();
      }
      if (data.version !== 5) throw new Conflict();
      writes(tx, data);
    });
    try {
      await attempt();
    } catch (error) {
      if (error.code !== 'permission-denied') throw error;
      await attempt();
    }
  };

  const transfer = (db, meet, { uid, name, to }) => run(db, meet, (tx, data) => {
    const eventId = `event-${uid}`;
    tx.update(doc(db, patient), {
      currentLocation: to,
      locationUpdatedAt: serverTimestamp(),
      lastUpdated: serverTimestamp(),
      version: 6,
      lastEventId: eventId,
    });
    addStats(tx, db, 'HPT-000001', { currentLocation: data.currentLocation, status: data.status },
      { currentLocation: to, status: data.status }, 6);
    tx.set(doc(db, `${patient}/history/${eventId}`), {
      eventId,
      patientId: 'HPT-000001',
      fromLocation: data.currentLocation,
      toLocation: to,
      timestamp: serverTimestamp(),
      updatedBy: uid,
      updatedByName: name,
    });
  });

  const readAll = async () => {
    const db = as('nurse1', 'nurse');
    return {
      now: (await getDoc(doc(db, patient))).data(),
      history: (await getDocs(collection(db, `${patient}/history`))).docs.map((d) => d.data()),
    };
  };

  const onlyOne = (results) => {
    const failed = results.filter((r) => r.status === 'rejected');
    assert.equal(failed.length, 1, 'exactly one of the two must fail');
    // The app turns this into the "changed by someone else" message. A
    // permission error instead would show the nurse "Try again".
    assert.ok(failed[0].reason instanceof Conflict, `unexpected error: ${failed[0].reason}`);
  };

  test('two nurses: one transfer wins, one history entry', async () => {
    const meet = bothHaveRead();
    onlyOne(await Promise.allSettled([
      transfer(as('nurse1', 'nurse'), meet, { uid: 'nurse1', name: 'Nora Nurse', to: 'icu' }),
      transfer(as('nurse2', 'nurse'), meet, { uid: 'nurse2', name: 'Ned Nurse', to: 'er' }),
    ]));

    const { now, history } = await readAll();
    assert.equal(now.version, 6);
    assert.equal(history.length, 1);
    assert.equal(history[0].toLocation, now.currentLocation);
    assert.equal(history[0].eventId, now.lastEventId);
  });

  test('a nurse and a doctor: one change wins', async () => {
    const meet = bothHaveRead();
    const doctorDb = as('doctor1', 'doctor');
    const results = await Promise.allSettled([
      transfer(as('nurse1', 'nurse'), meet, { uid: 'nurse1', name: 'Nora Nurse', to: 'icu' }),
      run(doctorDb, meet, (tx, data) => {
        tx.update(doc(doctorDb, patient), statusChange(6));
        addStats(tx, doctorDb, 'HPT-000001', data, { ...data, status: 'In Treatment' }, 6);
      }),
    ]);
    onlyOne(results);

    const nurseWon = results[0].status === 'fulfilled';
    const { now, history } = await readAll();
    assert.equal(now.version, 6);
    assert.equal(now.currentLocation, nurseWon ? 'icu' : 'ward-a');
    assert.equal(now.status, nurseWon ? 'Admitted' : 'In Treatment');
    assert.equal(history.length, nurseWon ? 1 : 0);
  });
});
