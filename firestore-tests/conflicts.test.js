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

import { nurseTransfer } from './transfer_helper.js';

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
    await setDoc(doc(db, 'users/nurse1'), { displayName: 'Nora Nurse', role: 'nurse' });
    await setDoc(doc(db, 'users/nurse2'), { displayName: 'Ned Nurse', role: 'nurse' });
  });
});

describe('every change raises the version by exactly one', () => {
  test('doctor: next version is accepted', async () => {
    await assertSucceeds(updateDoc(doc(as('doctor1', 'doctor'), patient), statusChange(6)));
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
      await assertFails(updateDoc(doc(as('doctor1', 'doctor'), patient), statusChange(version)));
    });
    test(`nurse: ${what} is rejected`, async () => {
      await assertFails(nurseTransfer(as('nurse1', 'nurse'), patient, { version }));
    });
  }

  test('doctor: leaving the version unchanged is rejected', async () => {
    const { version, ...withoutVersion } = statusChange(6);
    await assertFails(updateDoc(doc(as('doctor1', 'doctor'), patient), withoutVersion));
  });
});

describe('two devices at the same moment', () => {
  class Conflict extends Error {}

  // Makes both devices read the patient before either of them writes.
  function bothHaveRead() {
    let waiting = 0;
    let open;
    const gate = new Promise((resolve) => { open = resolve; });
    return () => {
      if (++waiting === 2) open();
      return gate;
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
      run(doctorDb, meet, (tx) => tx.update(doc(doctorDb, patient), statusChange(6))),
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
