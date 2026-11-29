// Tests for the #17 role matrix in ../firestore.rules (docs/permissions.md).
// Run with the emulator: `npm run test:emulator` (see README).
//
// For every role, the allowed write succeeds and every forbidden write is
// REJECTED by Firestore itself, not just hidden in the app.
import { readFileSync } from 'node:fs';
import { after, before, beforeEach, describe, test } from 'node:test';

import {
  assertFails,
  assertSucceeds,
  initializeTestEnvironment,
} from '@firebase/rules-unit-testing';
import { deleteDoc, doc, serverTimestamp, setDoc, updateDoc } from 'firebase/firestore';

import { nurseTransfer } from './transfer_helper.js';

let env;

const anonymous = () => env.unauthenticatedContext().firestore();
const nurse = () => env.authenticatedContext('nurse1', { role: 'nurse' }).firestore();
const doctor = () => env.authenticatedContext('doctor1', { role: 'doctor' }).firestore();
const noRole = () => env.authenticatedContext('norole1').firestore();
const wrongRole = () => env.authenticatedContext('admin1', { role: 'admin' }).firestore();

const patient = 'patients/HPT-TEST01';
const history = 'patients/HPT-TEST01/history/event-1';

// A doctor's status change as the app sends it. Nurse transfers use
// nurseTransfer() from transfer_helper.js (patient + history entry).
const statusChange = () => ({
  status: 'In Treatment',
  lastUpdated: serverTimestamp(),
  version: 2,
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
      patientId: 'HPT-TEST01', name: 'Test Patient', age: 40, condition: 'Test',
      currentLocation: 'ward-a', status: 'Admitted', version: 1,
    });
    await setDoc(doc(db, history), { fromLocation: 'er', toLocation: 'ward-a' });
    // Transfers must go to a known location since #18.
    await setDoc(doc(db, 'locations/icu'), { name: 'ICU' });
    await setDoc(doc(db, 'users/nurse1'), { displayName: 'Nora Nurse', role: 'nurse' });
  });
});

describe('nurse: may update the location only', () => {
  test('can transfer a patient', async () => {
    await assertSucceeds(nurseTransfer(nurse(), patient));
  });

  test('cannot change the status', async () => {
    await assertFails(updateDoc(doc(nurse(), patient), statusChange()));
  });

  test('cannot sneak a status change into a transfer', async () => {
    await assertFails(nurseTransfer(nurse(), patient, { update: { status: 'Discharged' } }));
  });

  for (const field of ['name', 'age', 'condition', 'patientId', 'admissionDate']) {
    test(`cannot change ${field} in a transfer`, async () => {
      await assertFails(nurseTransfer(nurse(), patient, { update: { [field]: 'X' } }));
    });
  }

  test('cannot write without changing the location', async () => {
    await assertFails(updateDoc(doc(nurse(), patient), { lastUpdated: serverTimestamp(), version: 2 }));
  });
});

describe('doctor: may update the status only', () => {
  test('can change the status', async () => {
    await assertSucceeds(updateDoc(doc(doctor(), patient), statusChange()));
  });

  test('cannot transfer a patient', async () => {
    await assertFails(nurseTransfer(doctor(), patient, { uid: 'doctor1' }));
  });

  test('cannot sneak a location change into a status change', async () => {
    await assertFails(updateDoc(doc(doctor(), patient), { ...statusChange(), currentLocation: 'icu' }));
  });

  for (const field of ['name', 'age', 'condition', 'patientId', 'locationUpdatedAt']) {
    test(`cannot change ${field} in a status change`, async () => {
      await assertFails(updateDoc(doc(doctor(), patient), { ...statusChange(), [field]: 'X' }));
    });
  }
});

describe('no role, unknown role or signed out: no writes at all', () => {
  for (const [who, db] of [['signed out', anonymous], ['no role', noRole], ['role "admin"', wrongRole]]) {
    test(`${who} cannot transfer`, async () => {
      await assertFails(nurseTransfer(db(), patient));
    });
    test(`${who} cannot change the status`, async () => {
      await assertFails(updateDoc(doc(db(), patient), statusChange()));
    });
  }
});

describe('nobody: create/delete patients, roles, history', () => {
  for (const [who, db] of [['nurse', nurse], ['doctor', doctor]]) {
    test(`${who} cannot create a patient`, async () => {
      await assertFails(setDoc(doc(db(), 'patients/HPT-NEW001'), { name: 'New', status: 'Admitted' }));
    });
    test(`${who} cannot delete a patient`, async () => {
      await assertFails(deleteDoc(doc(db(), patient)));
    });
    test(`${who} cannot overwrite a whole patient`, async () => {
      await assertFails(setDoc(doc(db(), patient), { name: 'Replaced' }));
    });
    test(`${who} cannot assign a role`, async () => {
      await assertFails(setDoc(doc(db(), 'users/norole1'), { displayName: 'Rory', role: who }));
    });
    test(`${who} cannot edit history`, async () => {
      await assertFails(updateDoc(doc(db(), history), { toLocation: 'icu' }));
    });
    test(`${who} cannot delete history`, async () => {
      await assertFails(deleteDoc(doc(db(), history)));
    });
  }
});
