// Tests for the #18 value checks in ../firestore.rules.
// Run with the emulator: `npm run test:emulator` (see README).
//
// The writer has the right role and changes only allowed fields (#17), but a
// VALUE is wrong. Firestore must reject every one of these.
import { readFileSync } from 'node:fs';
import { after, before, beforeEach, describe, test } from 'node:test';

import {
  assertFails,
  assertSucceeds,
  initializeTestEnvironment,
} from '@firebase/rules-unit-testing';
import { Timestamp, doc, serverTimestamp, setDoc, updateDoc } from 'firebase/firestore';

import { seedStats } from './stats_helper.js';
import { doctorStatusChange, nurseTransfer } from './transfer_helper.js';

let env;

const nurse = () => env.authenticatedContext('nurse1', { role: 'nurse' }).firestore();
const doctor = () => env.authenticatedContext('doctor1', { role: 'doctor' }).firestore();

const patient = 'patients/HPT-000001';
const badIdPatient = 'patients/not-a-valid-id';

const statusChange = (overrides = {}) => ({
  status: 'In Treatment',
  lastUpdated: serverTimestamp(),
  version: 2,
  ...overrides,
});

// A time the client made up instead of the server's clock.
const clientTime = () => Timestamp.fromDate(new Date('2026-01-01T12:00:00Z'));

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
    const data = { name: 'Test Patient', currentLocation: 'ward-a', status: 'Admitted', version: 1 };
    await setDoc(doc(db, patient), { patientId: 'HPT-000001', ...data });
    // Existing document whose ID does not match the format.
    await setDoc(doc(db, badIdPatient), { patientId: 'not-a-valid-id', ...data });
    await seedStats(db, [data, data]);
    await setDoc(doc(db, 'locations/icu'), { name: 'ICU' });
    await setDoc(doc(db, 'locations/ward-a'), { name: 'Ward A' });
    await setDoc(doc(db, 'users/nurse1'), { displayName: 'Nora Nurse', role: 'nurse' });
  });
});

describe('location must exist in locations', () => {
  test('transfer to a known location succeeds', async () => {
    await assertSucceeds(nurseTransfer(nurse(), patient));
  });

  for (const bad of ['mars', 'ICU', '', 'Discharged']) {
    test(`transfer to "${bad}" is rejected`, async () => {
      await assertFails(nurseTransfer(nurse(), patient, { to: bad }));
    });
  }

  test('a non-string location is rejected', async () => {
    // `to` sets both the patient and the history entry, so they agree and only
    // the location itself is wrong. locations/42 exists, so the string check
    // is the only thing left to reject the number 42.
    await env.withSecurityRulesDisabled((ctx) =>
      setDoc(doc(ctx.firestore(), 'locations/42'), { name: 'Forty-two' }));
    await assertFails(nurseTransfer(nurse(), patient, { to: 42 }));
  });
});

describe('status must be one of the four', () => {
  for (const ok of ['Admitted', 'In Treatment', 'Ready for Discharge', 'Discharged']) {
    test(`"${ok}" is accepted`, async () => {
      // The patient starts as Admitted, so use another value to change it.
      const from = ok === 'Admitted' ? 'Discharged' : 'Admitted';
      await env.withSecurityRulesDisabled((ctx) =>
        updateDoc(doc(ctx.firestore(), patient), { status: from }));
      await assertSucceeds(doctorStatusChange(doctor(), patient, statusChange({ status: ok }), {
        before: { currentLocation: 'ward-a', status: from },
      }));
    });
  }

  for (const bad of ['discharged', 'Dead', 'In treatment', '', 'ICU']) {
    test(`"${bad}" is rejected`, async () => {
      await assertFails(doctorStatusChange(doctor(), patient, statusChange({ status: bad })));
    });
  }
});

describe('timestamps must be server time', () => {
  test('nurse: client-made locationUpdatedAt is rejected', async () => {
    await assertFails(nurseTransfer(nurse(), patient, { update: { locationUpdatedAt: clientTime() } }));
  });

  test('nurse: client-made lastUpdated is rejected', async () => {
    await assertFails(nurseTransfer(nurse(), patient, { update: { lastUpdated: clientTime() } }));
  });

  test('nurse: leaving the timestamps out is rejected', async () => {
    await assertFails(doctorStatusChange(nurse(), patient, { currentLocation: 'icu', version: 2 }));
  });

  test('doctor: client-made lastUpdated is rejected', async () => {
    await assertFails(doctorStatusChange(doctor(), patient, statusChange({ lastUpdated: clientTime() })));
  });

  test('doctor: leaving lastUpdated out is rejected', async () => {
    await assertFails(doctorStatusChange(doctor(), patient, { status: 'In Treatment', version: 2 }));
  });
});

describe('patient ID must match the format', () => {
  test('nurse cannot transfer a patient with a malformed ID', async () => {
    await assertFails(nurseTransfer(nurse(), badIdPatient));
  });

  test('doctor cannot change the status of a patient with a malformed ID', async () => {
    await assertFails(doctorStatusChange(doctor(), badIdPatient, statusChange()));
  });
});
