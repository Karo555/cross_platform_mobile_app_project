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

let env;

const nurse = () => env.authenticatedContext('nurse1', { role: 'nurse' }).firestore();
const doctor = () => env.authenticatedContext('doctor1', { role: 'doctor' }).firestore();

const patient = 'patients/HPT-000001';
const badIdPatient = 'patients/not-a-valid-id';

const transfer = (overrides = {}) => ({
  currentLocation: 'icu',
  locationUpdatedAt: serverTimestamp(),
  lastUpdated: serverTimestamp(),
  version: 2,
  ...overrides,
});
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
    await setDoc(doc(db, 'locations/icu'), { name: 'ICU' });
    await setDoc(doc(db, 'locations/ward-a'), { name: 'Ward A' });
  });
});

describe('location must exist in locations', () => {
  test('transfer to a known location succeeds', async () => {
    await assertSucceeds(updateDoc(doc(nurse(), patient), transfer()));
  });

  for (const bad of ['mars', 'ICU', '', 'Discharged']) {
    test(`transfer to "${bad}" is rejected`, async () => {
      await assertFails(updateDoc(doc(nurse(), patient), transfer({ currentLocation: bad })));
    });
  }

  test('a non-string location is rejected', async () => {
    await assertFails(updateDoc(doc(nurse(), patient), transfer({ currentLocation: 42 })));
  });
});

describe('status must be one of the four', () => {
  for (const ok of ['Admitted', 'In Treatment', 'Ready for Discharge', 'Discharged']) {
    test(`"${ok}" is accepted`, async () => {
      // The patient starts as Admitted, so use another value to change it.
      const from = ok === 'Admitted' ? 'Discharged' : 'Admitted';
      await env.withSecurityRulesDisabled((ctx) =>
        updateDoc(doc(ctx.firestore(), patient), { status: from }));
      await assertSucceeds(updateDoc(doc(doctor(), patient), statusChange({ status: ok })));
    });
  }

  for (const bad of ['discharged', 'Dead', 'In treatment', '', 'ICU']) {
    test(`"${bad}" is rejected`, async () => {
      await assertFails(updateDoc(doc(doctor(), patient), statusChange({ status: bad })));
    });
  }
});

describe('timestamps must be server time', () => {
  test('nurse: client-made locationUpdatedAt is rejected', async () => {
    await assertFails(updateDoc(doc(nurse(), patient), transfer({ locationUpdatedAt: clientTime() })));
  });

  test('nurse: client-made lastUpdated is rejected', async () => {
    await assertFails(updateDoc(doc(nurse(), patient), transfer({ lastUpdated: clientTime() })));
  });

  test('nurse: leaving the timestamps out is rejected', async () => {
    await assertFails(updateDoc(doc(nurse(), patient), { currentLocation: 'icu', version: 2 }));
  });

  test('doctor: client-made lastUpdated is rejected', async () => {
    await assertFails(updateDoc(doc(doctor(), patient), statusChange({ lastUpdated: clientTime() })));
  });

  test('doctor: leaving lastUpdated out is rejected', async () => {
    await assertFails(updateDoc(doc(doctor(), patient), { status: 'In Treatment', version: 2 }));
  });
});

describe('patient ID must match the format', () => {
  test('nurse cannot transfer a patient with a malformed ID', async () => {
    await assertFails(updateDoc(doc(nurse(), badIdPatient), transfer()));
  });

  test('doctor cannot change the status of a patient with a malformed ID', async () => {
    await assertFails(updateDoc(doc(doctor(), badIdPatient), statusChange()));
  });
});
