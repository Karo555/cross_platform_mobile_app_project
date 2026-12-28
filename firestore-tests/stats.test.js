// Tests for #92 in ../firestore.rules: the receptionist role and the hospital
// totals in stats/hospital. Run with the emulator: `npm run test:emulator`.
//
// Receptionists see only the totals, never patient records. The totals change
// only together with a patient, in the same write, and exactly as that
// patient changes, so nobody can fake them and they can't drift.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { after, before, beforeEach, describe, test } from 'node:test';

import {
  assertFails,
  assertSucceeds,
  initializeTestEnvironment,
} from '@firebase/rules-unit-testing';
import {
  collection, deleteDoc, deleteField, doc, getDoc, getDocs, increment, serverTimestamp, setDoc,
  updateDoc, writeBatch,
} from 'firebase/firestore';

import { seedStats, statsDoc } from './stats_helper.js';
import { doctorStatusChange, nurseTransfer } from './transfer_helper.js';

let env;

const rules = readFileSync(new URL('../firestore.rules', import.meta.url), 'utf8');

const anonymous = () => env.unauthenticatedContext().firestore();
const nurse = () => env.authenticatedContext('nurse1', { role: 'nurse' }).firestore();
const doctor = () => env.authenticatedContext('doctor1', { role: 'doctor' }).firestore();
const receptionist = () =>
  env.authenticatedContext('receptionist1', { role: 'receptionist' }).firestore();
const noRole = () => env.authenticatedContext('norole1').firestore();

// Three synthetic patients: two counted, one discharged.
const patients = {
  'HPT-000001': { currentLocation: 'ward-a', status: 'Admitted' },
  'HPT-000002': { currentLocation: 'icu', status: 'In Treatment' },
  'HPT-000003': { currentLocation: 'er', status: 'Discharged' },
};
const one = 'patients/HPT-000001';
const discharged = 'patients/HPT-000003';

const statusChange = (status, version = 2) => ({
  status, lastUpdated: serverTimestamp(), version,
});

async function seed(testEnv) {
  await testEnv.clearFirestore();
  await testEnv.withSecurityRulesDisabled(async (ctx) => {
    const db = ctx.firestore();
    for (const [patientId, data] of Object.entries(patients)) {
      await setDoc(doc(db, `patients/${patientId}`), {
        patientId, name: 'Test Patient', ...data, version: 1,
      });
    }
    await setDoc(doc(db, `${one}/history/old-event`), { fromLocation: 'er', toLocation: 'ward-a' });
    for (const id of ['er', 'icu', 'ward-a']) await setDoc(doc(db, `locations/${id}`), { name: id });
    await setDoc(doc(db, 'users/nurse1'), { displayName: 'Nora Nurse', role: 'nurse' });
    await setDoc(doc(db, 'users/receptionist1'), { displayName: 'Rita Reception', role: 'receptionist' });
    await seedStats(db, Object.values(patients));
  });
}

before(async () => {
  env = await initializeTestEnvironment({ projectId: 'demo-rules-test', firestore: { rules } });
});

after(() => env.cleanup());

beforeEach(() => seed(env));

async function storedStats() {
  let stats;
  await env.withSecurityRulesDisabled(async (ctx) => {
    stats = (await getDoc(doc(ctx.firestore(), statsDoc))).data();
  });
  return stats;
}

// A transfer of HPT-000001 (ward-a -> icu, version 2) whose totals update is
// `stats`, to send wrong numbers.
function transferWithStats(db, stats) {
  const batch = writeBatch(db);
  batch.update(doc(db, one), {
    currentLocation: 'icu',
    locationUpdatedAt: serverTimestamp(),
    lastUpdated: serverTimestamp(),
    version: 2,
    lastEventId: 'event-1',
  });
  batch.set(doc(db, `${one}/history/event-1`), {
    eventId: 'event-1',
    patientId: 'HPT-000001',
    fromLocation: 'ward-a',
    toLocation: 'icu',
    timestamp: serverTimestamp(),
    updatedBy: 'nurse1',
    updatedByName: 'Nora Nurse',
  });
  batch.set(doc(db, statsDoc), stats, { merge: true });
  return batch.commit();
}

const lastChange = { patientId: 'HPT-000001', version: 2 };

describe('receptionist: sees the totals and nothing else', () => {
  test('can read the totals', async () => {
    await assertSucceeds(getDoc(doc(receptionist(), statsDoc)));
  });

  test('can read the locations (department names)', async () => {
    await assertSucceeds(getDoc(doc(receptionist(), 'locations/icu')));
  });

  test('cannot read a patient', async () => {
    await assertFails(getDoc(doc(receptionist(), one)));
  });

  test('cannot list patients', async () => {
    await assertFails(getDocs(collection(receptionist(), 'patients')));
  });

  test('cannot read history', async () => {
    await assertFails(getDoc(doc(receptionist(), `${one}/history/old-event`)));
  });

  test("cannot read someone else's profile", async () => {
    await assertFails(getDoc(doc(receptionist(), 'users/nurse1')));
  });

  test('cannot transfer a patient', async () => {
    await assertFails(nurseTransfer(receptionist(), one, { uid: 'receptionist1', name: 'Rita Reception' }));
  });

  test('cannot change a status', async () => {
    await assertFails(doctorStatusChange(receptionist(), one, statusChange('In Treatment')));
  });

  test('cannot change the totals', async () => {
    await assertFails(updateDoc(doc(receptionist(), statsDoc), { 'byLocation.icu': increment(1) }));
  });

  // Changes no number and matches the stored patient, so only the role check
  // can reject it.
  test('cannot write the totals at all, not even without changing a number', async () => {
    await assertFails(updateDoc(doc(receptionist(), statsDoc), {
      lastChange: { patientId: 'HPT-000001', version: 1 },
    }));
  });
});

describe('who can read the totals', () => {
  for (const [who, db] of [['nurse', nurse], ['doctor', doctor]]) {
    test(`${who} can`, async () => {
      await assertSucceeds(getDoc(doc(db(), statsDoc)));
    });
  }
  for (const [who, db] of [['signed out', anonymous], ['no role', noRole]]) {
    test(`${who} cannot`, async () => {
      await assertFails(getDoc(doc(db(), statsDoc)));
    });
  }
});

describe('the totals follow every patient change', () => {
  test('transfer: from-department -1, to-department +1', async () => {
    await assertSucceeds(nurseTransfer(nurse(), one));
    const stats = await storedStats();
    assert.deepEqual(stats.byLocation, { 'ward-a': 0, icu: 2 });
    assert.deepEqual(stats.byStatus, { Admitted: 1, 'In Treatment': 1 });
    assert.deepEqual(stats.lastChange, lastChange);
  });

  test('status change: old status -1, new status +1', async () => {
    await assertSucceeds(doctorStatusChange(doctor(), one, statusChange('In Treatment')));
    const stats = await storedStats();
    assert.deepEqual(stats.byLocation, { 'ward-a': 1, icu: 1 });
    assert.deepEqual(stats.byStatus, { Admitted: 0, 'In Treatment': 2 });
  });

  test('discharge: old status -1 and department -1', async () => {
    await assertSucceeds(doctorStatusChange(doctor(), one, statusChange('Discharged')));
    const stats = await storedStats();
    assert.deepEqual(stats.byLocation, { 'ward-a': 0, icu: 1 });
    assert.deepEqual(stats.byStatus, { Admitted: 0, 'In Treatment': 1 });
  });

  test('re-admitting a discharged patient: status +1 and department +1', async () => {
    await assertSucceeds(doctorStatusChange(doctor(), discharged, statusChange('Admitted'), {
      before: patients['HPT-000003'],
    }));
    const stats = await storedStats();
    assert.deepEqual(stats.byLocation, { 'ward-a': 1, icu: 1, er: 1 });
    assert.deepEqual(stats.byStatus, { Admitted: 2, 'In Treatment': 1 });
  });

  test('moving a discharged patient changes no number', async () => {
    await assertSucceeds(nurseTransfer(nurse(), discharged, { from: 'er', status: 'Discharged' }));
    const stats = await storedStats();
    assert.deepEqual(stats.byLocation, { 'ward-a': 1, icu: 1 });
    assert.deepEqual(stats.lastChange, { patientId: 'HPT-000003', version: 2 });
  });
});

describe('the totals cannot be skipped or faked', () => {
  test('a transfer without the totals update is rejected', async () => {
    await assertFails(nurseTransfer(nurse(), one, { stats: false }));
  });

  test('a status change without the totals update is rejected', async () => {
    await assertFails(doctorStatusChange(doctor(), one, statusChange('In Treatment'), { stats: false }));
  });

  test('the right numbers are accepted (control for the tests below)', async () => {
    await assertSucceeds(transferWithStats(nurse(), {
      byLocation: { 'ward-a': increment(-1), icu: increment(1) }, lastChange,
    }));
  });

  for (const [what, stats] of [
    ['counting the patient twice', { byLocation: { 'ward-a': increment(-1), icu: increment(2) }, lastChange }],
    ['forgetting the old department', { byLocation: { icu: increment(1) }, lastChange }],
    ['changing another department too', {
      byLocation: { 'ward-a': increment(-1), icu: increment(1), er: increment(5) }, lastChange,
    }],
    ['changing a status in a transfer', {
      byLocation: { 'ward-a': increment(-1), icu: increment(1) },
      byStatus: { Admitted: increment(-1) },
      lastChange,
    }],
    ['naming another patient', {
      byLocation: { 'ward-a': increment(-1), icu: increment(1) },
      lastChange: { patientId: 'HPT-000002', version: 2 },
    }],
    ['the old version', {
      byLocation: { 'ward-a': increment(-1), icu: increment(1) },
      lastChange: { patientId: 'HPT-000001', version: 1 },
    }],
    ['an extra field', {
      byLocation: { 'ward-a': increment(-1), icu: increment(1) }, lastChange, total: 99,
    }],
  ]) {
    test(`${what} is rejected`, async () => {
      await assertFails(transferWithStats(nurse(), stats));
    });
  }

  test('counting the move of a discharged patient is rejected', async () => {
    const db = nurse();
    const batch = writeBatch(db);
    batch.update(doc(db, discharged), {
      currentLocation: 'icu',
      locationUpdatedAt: serverTimestamp(),
      lastUpdated: serverTimestamp(),
      version: 2,
      lastEventId: 'event-d',
    });
    batch.set(doc(db, `${discharged}/history/event-d`), {
      eventId: 'event-d', patientId: 'HPT-000003', fromLocation: 'er', toLocation: 'icu',
      timestamp: serverTimestamp(), updatedBy: 'nurse1', updatedByName: 'Nora Nurse',
    });
    batch.set(doc(db, statsDoc), {
      byLocation: { er: increment(-1), icu: increment(1) },
      lastChange: { patientId: 'HPT-000003', version: 2 },
    }, { merge: true });
    await assertFails(batch.commit());
  });

  test('changing the totals without a patient change is rejected', async () => {
    await assertFails(updateDoc(doc(nurse(), statsDoc), {
      'byLocation.icu': increment(1),
      lastChange: { patientId: 'HPT-000001', version: 1 },
    }));
  });

  for (const [who, db] of [['nurse', nurse], ['doctor', doctor]]) {
    test(`${who} cannot delete the totals`, async () => {
      await assertFails(deleteDoc(doc(db(), statsDoc)));
    });
    test(`${who} cannot replace the totals`, async () => {
      await assertFails(setDoc(doc(db(), statsDoc), { byLocation: {}, byStatus: {} }));
    });
  }
});

// The other test files add the correct totals update to every write they
// expect to be rejected, so that only the rule they test rejects it. This
// checks that: with the patient and history rules switched off, those writes
// succeed, so the totals rule alone does not reject them.
describe('the totals rule does not hide the other rules', () => {
  let weakEnv;

  before(async () => {
    const weakened = rules
      .replace(/allow update: if isValidPatientId\(patientId\)[\s\S]*?updatesStats\(patientId\);/,
        'allow update: if true;')
      .replace('allow create: if isTransferEntry(patientId, eventId);', 'allow create: if true;');
    assert.notEqual(weakened, rules);
    assert.match(weakened, /allow update: if true;/);
    assert.match(weakened, /allow create: if true;/);
    weakEnv = await initializeTestEnvironment({
      projectId: 'demo-rules-test-totals', firestore: { rules: weakened },
    });
  });

  after(() => weakEnv.cleanup());

  beforeEach(() => seed(weakEnv));

  const weakNurse = () => weakEnv.authenticatedContext('nurse1', { role: 'nurse' }).firestore();
  const weakDoctor = () => weakEnv.authenticatedContext('doctor1', { role: 'doctor' }).firestore();

  for (const [what, write] of [
    ['a transfer by a doctor', () => nurseTransfer(weakDoctor(), one, { uid: 'doctor1', name: 'X' })],
    ['a status change by a nurse', () => doctorStatusChange(weakNurse(), one, statusChange('In Treatment'))],
    ['a transfer to an unknown location', () => nurseTransfer(weakNurse(), one, { to: 'mars' })],
    ['a transfer with a client-made time', () => nurseTransfer(weakNurse(), one, {
      update: { lastUpdated: new Date('2026-01-01') },
    })],
    ['a transfer that sneaks in a status', () => nurseTransfer(weakNurse(), one, {
      update: { status: 'Discharged' },
    })],
    ['a status change that sneaks in a location', () => doctorStatusChange(weakDoctor(), one, {
      ...statusChange('In Treatment'), currentLocation: 'icu',
    })],
    ['an invalid status', () => doctorStatusChange(weakDoctor(), one, statusChange('Dead'))],
    ['a skipped version', () => doctorStatusChange(weakDoctor(), one, statusChange('In Treatment', 99))],
    ['a history entry with a made-up fromLocation', () => nurseTransfer(weakNurse(), one, {
      entryFields: { fromLocation: 'er' },
    })],
  ]) {
    test(`${what} passes the totals rule`, async () => {
      await assertSucceeds(write());
    });
  }
});

// The other way round: a few writes are rejected by the totals rule AND by the
// rule their own test is about (a location that is a number or empty, a
// missing version). With the totals switched off here, only that rule can
// reject them, so a broken check still makes a test fail.
describe('with the totals switched off, the other rules still reject', () => {
  let noTotalsEnv;

  before(async () => {
    const withoutTotals = rules
      .replace('\n                    && updatesStats(patientId);', ';')
      .replace('allow update: if isStatsUpdate();', 'allow update: if true;');
    assert.doesNotMatch(withoutTotals, /&& updatesStats\(patientId\)/);
    assert.match(withoutTotals, /allow update: if true;/);
    noTotalsEnv = await initializeTestEnvironment({
      projectId: 'demo-rules-test-no-totals', firestore: { rules: withoutTotals },
    });
  });

  after(() => noTotalsEnv.cleanup());

  beforeEach(async () => {
    await seed(noTotalsEnv);
    // locations/42 exists, so only the "location is text" check can reject 42.
    await noTotalsEnv.withSecurityRulesDisabled((ctx) =>
      setDoc(doc(ctx.firestore(), 'locations/42'), { name: 'Forty-two' }));
  });

  const nurseHere = () => noTotalsEnv.authenticatedContext('nurse1', { role: 'nurse' }).firestore();

  test('control: a normal transfer succeeds without the totals', async () => {
    await assertSucceeds(nurseTransfer(nurseHere(), one, { stats: false }));
  });

  for (const [what, options] of [
    ['a location that is a number', { to: 42 }],
    ['an empty location', { to: '' }],
    ['a missing version', { update: { version: deleteField() } }],
  ]) {
    test(`${what} is rejected`, async () => {
      await assertFails(nurseTransfer(nurseHere(), one, { ...options, stats: false }));
    });
  }

  test('a status change with a missing version is rejected', async () => {
    const db = noTotalsEnv.authenticatedContext('doctor1', { role: 'doctor' }).firestore();
    await assertFails(doctorStatusChange(db, one, {
      status: 'In Treatment', lastUpdated: serverTimestamp(), version: deleteField(),
    }, { stats: false }));
  });
});
