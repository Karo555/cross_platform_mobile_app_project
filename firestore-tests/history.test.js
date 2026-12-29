// Tests for the #23 history rules in ../firestore.rules.
// Run with the emulator: `npm run test:emulator` (see README).
//
// A history entry may only be created in the SAME atomic write that
// transfers the patient, and can never be edited or deleted.
import { readFileSync } from 'node:fs';
import { after, before, beforeEach, describe, test } from 'node:test';

import {
  assertFails,
  assertSucceeds,
  initializeTestEnvironment,
} from '@firebase/rules-unit-testing';
import {
  Timestamp, deleteDoc, doc, serverTimestamp, setDoc, updateDoc, writeBatch,
} from 'firebase/firestore';

import { addStats, seedStats } from './stats_helper.js';
import { doctorStatusChange } from './transfer_helper.js';

let env;

const nurse = () => env.authenticatedContext('nurse1', { role: 'nurse' }).firestore();
const doctor = () => env.authenticatedContext('doctor1', { role: 'doctor' }).firestore();
const noRole = () => env.authenticatedContext('norole1').firestore();

const patientId = 'HPT-000001';
const patient = `patients/${patientId}`;
const oldEntry = `${patient}/history/old-event`;

const patientUpdate = (to = 'icu', version = 2) => ({
  currentLocation: to,
  locationUpdatedAt: serverTimestamp(),
  lastUpdated: serverTimestamp(),
  version,
});

const entry = (eventId, overrides = {}) => ({
  eventId,
  patientId,
  fromLocation: 'ward-a',
  toLocation: 'icu',
  timestamp: serverTimestamp(),
  updatedBy: 'nurse1',
  updatedByName: 'Nora Nurse',
  ...overrides,
});

// One atomic write: move the patient AND add the history entry, plus the
// totals (#92). `from` is where the patient really is, for the totals.
function transfer(db, { eventId = 'event-1', from = 'ward-a', update = patientUpdate(), fields = {} } = {}) {
  const batch = writeBatch(db);
  batch.update(doc(db, patient), { lastEventId: eventId, ...update });
  batch.set(doc(db, `${patient}/history/${eventId}`), entry(eventId, fields));
  addStats(batch, db, patientId, { currentLocation: from, status: 'Admitted' },
    { currentLocation: update.currentLocation, status: 'Admitted' }, update.version);
  return batch.commit();
}

// The totals for the hand-built batches below: ward-a -> icu, version 2.
function addTransferStats(batch, db) {
  addStats(batch, db, patientId, { currentLocation: 'ward-a', status: 'Admitted' },
    { currentLocation: 'icu', status: 'Admitted' }, 2);
}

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
      patientId, name: 'Test Patient', currentLocation: 'ward-a', status: 'Admitted', version: 1,
    });
    await setDoc(doc(db, oldEntry), entry('old-event', { fromLocation: 'er', toLocation: 'ward-a' }));
    await seedStats(db, [{ currentLocation: 'ward-a', status: 'Admitted' }]);
    await setDoc(doc(db, 'locations/icu'), { name: 'ICU' });
    await setDoc(doc(db, 'locations/ward-a'), { name: 'Ward A' });
    await setDoc(doc(db, 'users/nurse1'), { displayName: 'Nora Nurse', role: 'nurse' });
  });
});

describe('created only as part of a transfer', () => {
  test('nurse: transfer + entry in one write succeeds', async () => {
    await assertSucceeds(transfer(nurse()));
  });

  test('an entry on its own (no transfer) is rejected', async () => {
    await assertFails(setDoc(doc(nurse(), `${patient}/history/event-1`), entry('event-1')));
  });

  test('entry whose toLocation is not where the patient goes is rejected', async () => {
    await assertFails(transfer(nurse(), { fields: { toLocation: 'ward-a' } }));
  });

  test('entry with a made-up fromLocation is rejected', async () => {
    await assertFails(transfer(nurse(), { fields: { fromLocation: 'er' } }));
  });

  test('transfer that does not raise the version by one is rejected', async () => {
    await assertFails(transfer(nurse(), { update: patientUpdate('icu', 5) }));
  });

  test('doctor cannot create an entry', async () => {
    await assertFails(transfer(doctor()));
  });

  test('user without a role cannot create an entry', async () => {
    await assertFails(transfer(noRole()));
  });
});

describe('entry fields must be honest', () => {
  for (const [what, fields] of [
    ['someone else as updatedBy', { updatedBy: 'nurse2' }],
    ['a different updatedByName', { updatedByName: 'Somebody Else' }],
    ['a client-made timestamp', { timestamp: Timestamp.fromDate(new Date('2026-01-01')) }],
    ['another patientId', { patientId: 'HPT-000002' }],
    ['an eventId different from the document ID', { eventId: 'other-id' }],
    ['an extra field', { note: 'hello' }],
  ]) {
    test(`${what} is rejected`, async () => {
      await assertFails(transfer(nurse(), { fields }));
    });
  }

  test('a missing field is rejected', async () => {
    const db = nurse();
    const batch = writeBatch(db);
    batch.update(doc(db, patient), { lastEventId: 'event-1', ...patientUpdate() });
    const { updatedByName, ...withoutName } = entry('event-1');
    batch.set(doc(db, `${patient}/history/event-1`), withoutName);
    addTransferStats(batch, db);
    await assertFails(batch.commit());
  });
});

describe('#22: a transfer needs its history entry', () => {
  test('moving a patient without a history entry is rejected', async () => {
    await assertFails(doctorStatusChange(nurse(), patient, { lastEventId: 'event-1', ...patientUpdate() }));
  });

  test('lastEventId must name the entry written in the same transfer', async () => {
    const db = nurse();
    const batch = writeBatch(db);
    batch.update(doc(db, patient), { lastEventId: 'event-OTHER', ...patientUpdate() });
    batch.set(doc(db, `${patient}/history/event-1`), entry('event-1'));
    addTransferStats(batch, db);
    await assertFails(batch.commit());
  });

  test('lastEventId is required', async () => {
    const db = nurse();
    const batch = writeBatch(db);
    batch.update(doc(db, patient), patientUpdate());
    batch.set(doc(db, `${patient}/history/event-1`), entry('event-1'));
    addTransferStats(batch, db);
    await assertFails(batch.commit());
  });

  test('writing a finished transfer again (same eventId) is rejected, so the app must check first (#34)', async () => {
    await assertSucceeds(transfer(nurse()));
    // The patient is now in icu, version 2. Same eventId again, onwards:
    await assertFails(transfer(nurse(), {
      from: 'icu',
      update: patientUpdate('ward-a', 3),
      fields: { fromLocation: 'icu', toLocation: 'ward-a' },
    }));
  });

  test('two transfers with different eventIds both succeed', async () => {
    await assertSucceeds(transfer(nurse()));
    await assertSucceeds(transfer(nurse(), {
      eventId: 'event-2',
      from: 'icu',
      update: patientUpdate('ward-a', 3),
      fields: { fromLocation: 'icu', toLocation: 'ward-a' },
    }));
  });

  // Karolina's case from the #76 review: one move, two entries in the
  // same batch. History can't be deleted, so a duplicate would be permanent.
  test('one transfer writing two history entries is rejected', async () => {
    const db = nurse();
    const batch = writeBatch(db);
    batch.update(doc(db, patient), { lastEventId: 'event-a', ...patientUpdate() });
    batch.set(doc(db, `${patient}/history/event-a`), entry('event-a'));
    batch.set(doc(db, `${patient}/history/event-b`), entry('event-b'));
    addTransferStats(batch, db);
    await assertFails(batch.commit());
  });
});

describe('nobody can edit or delete history', () => {
  for (const [who, db] of [['nurse', nurse], ['doctor', doctor], ['no role', noRole]]) {
    test(`${who} cannot update an entry`, async () => {
      await assertFails(updateDoc(doc(db(), oldEntry), { toLocation: 'icu' }));
    });
    test(`${who} cannot delete an entry`, async () => {
      await assertFails(deleteDoc(doc(db(), oldEntry)));
    });
  }

  test('nurse cannot overwrite an entry inside a transfer', async () => {
    await assertFails(transfer(nurse(), { eventId: 'old-event' }));
  });
});
