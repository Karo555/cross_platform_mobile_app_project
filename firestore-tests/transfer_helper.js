// Patient changes as the app makes them: one atomic write.
// - nurseTransfer: patient + history entry named by lastEventId (#22)
// - doctorStatusChange: patient
// Both also update the totals in stats/hospital (#92), as the rules require.
// `update` and `entryFields` can override fields to test rejections; the
// totals then follow the overridden values, so only the tested thing is wrong.
import { doc, serverTimestamp, writeBatch } from 'firebase/firestore';

import { addStats } from './stats_helper.js';

let counter = 0;

const patientIdOf = (patientPath) => patientPath.split('/')[1];

// The patient after the change, for the totals: where they are and their status.
const afterChange = (before, update) => ({
  currentLocation: 'currentLocation' in update ? update.currentLocation : before.currentLocation,
  status: 'status' in update ? update.status : before.status,
});

// lastChange.version copies the version the write sends, also a wrong one, so
// that a version test is rejected by the version rule, not by the totals.
const versionFor = (version) =>
  typeof version === 'number' || typeof version === 'string' ? version : -1;

export function nurseTransfer(db, patientPath, {
  to = 'icu',
  from = 'ward-a',
  status = 'Admitted',
  version = 2,
  eventId = `transfer-${++counter}`,
  uid = 'nurse1',
  name = 'Nora Nurse',
  update = {},
  entryFields = {},
  stats = true,
} = {}) {
  const batch = writeBatch(db);
  const patientUpdate = {
    currentLocation: to,
    locationUpdatedAt: serverTimestamp(),
    lastUpdated: serverTimestamp(),
    version,
    lastEventId: eventId,
    ...update,
  };
  batch.update(doc(db, patientPath), patientUpdate);
  batch.set(doc(db, `${patientPath}/history/${eventId}`), {
    eventId,
    patientId: patientIdOf(patientPath),
    fromLocation: from,
    toLocation: to,
    timestamp: serverTimestamp(),
    updatedBy: uid,
    updatedByName: name,
    ...entryFields,
  });
  if (stats) {
    const before = { currentLocation: from, status };
    addStats(batch, db, patientIdOf(patientPath), before,
      afterChange(before, patientUpdate), versionFor(patientUpdate.version));
  }
  return batch.commit();
}

// `update` is the whole patient update, e.g. { status, lastUpdated, version }.
// `before` is the patient as stored, for the totals.
export function doctorStatusChange(db, patientPath, update, {
  before = { currentLocation: 'ward-a', status: 'Admitted' },
  stats = true,
} = {}) {
  const batch = writeBatch(db);
  batch.update(doc(db, patientPath), update);
  if (stats) {
    addStats(batch, db, patientIdOf(patientPath), before,
      afterChange(before, update), versionFor(update.version));
  }
  return batch.commit();
}
