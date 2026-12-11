// A transfer as the app does it (#22): one atomic write that updates the
// patient AND creates the history entry named by lastEventId.
// `update` and `entryFields` can override fields to test rejections.
import { doc, serverTimestamp, writeBatch } from 'firebase/firestore';

let counter = 0;

export function nurseTransfer(db, patientPath, {
  to = 'icu',
  from = 'ward-a',
  version = 2,
  eventId = `transfer-${++counter}`,
  uid = 'nurse1',
  name = 'Nora Nurse',
  update = {},
  entryFields = {},
} = {}) {
  const batch = writeBatch(db);
  batch.update(doc(db, patientPath), {
    currentLocation: to,
    locationUpdatedAt: serverTimestamp(),
    lastUpdated: serverTimestamp(),
    version,
    lastEventId: eventId,
    ...update,
  });
  batch.set(doc(db, `${patientPath}/history/${eventId}`), {
    eventId,
    patientId: patientPath.split('/')[1],
    fromLocation: from,
    toLocation: to,
    timestamp: serverTimestamp(),
    updatedBy: uid,
    updatedByName: name,
    ...entryFields,
  });
  return batch.commit();
}
