// #92: every patient change must update the totals in stats/hospital in the
// same write. These helpers add the CORRECT totals update to a change, so a
// test that expects a rejection fails for the reason it tests, not because
// the totals were missing.
import { doc, increment, setDoc } from 'firebase/firestore';

export const statsDoc = 'stats/hospital';

// Discharged patients are not counted anywhere.
const isCounted = (patient) => patient.status !== 'Discharged';

// The totals for a list of patients, as the seed script writes them.
export function statsFor(patients, lastChange = { patientId: 'none', version: 0 }) {
  const byLocation = {};
  const byStatus = {};
  for (const patient of patients.filter(isCounted)) {
    byLocation[patient.currentLocation] = (byLocation[patient.currentLocation] ?? 0) + 1;
    byStatus[patient.status] = (byStatus[patient.status] ?? 0) + 1;
  }
  return { byLocation, byStatus, lastChange };
}

// Writes stats/hospital with the rules switched off, like the seed script.
export function seedStats(db, patients) {
  return setDoc(doc(db, statsDoc), statsFor(patients));
}

// The totals update for one patient going from `before` to `after`
// ({currentLocation, status}), to put in the same batch or transaction.
// increment() adds to the stored number, so the app doesn't have to read the
// totals first, and two changes to different patients don't block each other.
export function statsUpdate(patientId, before, after, version) {
  const byLocation = {};
  const byStatus = {};
  const add = (map, key, by) => {
    if (key === undefined || key === '') return;
    map[key] = (map[key] ?? 0) + by;
  };
  if (isCounted(before)) {
    add(byLocation, before.currentLocation, -1);
    add(byStatus, before.status, -1);
  }
  if (isCounted(after)) {
    add(byLocation, after.currentLocation, 1);
    add(byStatus, after.status, 1);
  }
  const increments = (map) => Object.fromEntries(
    Object.entries(map).filter(([, by]) => by !== 0).map(([key, by]) => [key, increment(by)]),
  );
  // Leave out a map with no changes: in a merge, an empty map would replace
  // the stored one and wipe its counts.
  const update = { lastChange: { patientId, version } };
  for (const [field, map] of [['byLocation', byLocation], ['byStatus', byStatus]]) {
    const changes = increments(map);
    if (Object.keys(changes).length > 0) update[field] = changes;
  }
  return update;
}

// Adds the totals update to a batch or transaction. merge: only the counts
// named in the update change; the others keep their stored value.
export function addStats(writer, db, patientId, before, after, version) {
  writer.set(doc(db, statsDoc), statsUpdate(patientId, before, after, version), { merge: true });
}
