# Concurrency policy (#35)

What happens when two people change the same patient at almost the same time.

**Policy: the first change wins. The second is rejected, and the person is asked to refresh.** Nothing is merged or overwritten without anyone noticing.

## How it works

Every patient has a `version` number, and every transfer or status change raises it by one.

1. A screen shows the patient at, say, version 5.
2. The nurse or doctor confirms. The app sends `expectedVersion: 5`, the version they were looking at.
3. Inside a Firestore transaction, the app reads the patient again. If the version is no longer 5, it writes nothing and throws `PatientConflict`.
4. Otherwise it writes the change with version 6.

If two devices get past step 3 together, Firestore accepts the first commit, and the rules reject the second because its version is out of date. The app sees only `permission-denied`, so it runs the transaction once more. That run reads version 6 and stops at step 3.

The dialog then says that someone else changed the patient, and offers **Refresh** instead of a retry. A retry could not work, and the person should first see what changed.

## Enforced by the backend

`firestore.rules` accepts a patient update only if the new `version` is exactly the stored one plus one (`raisesVersionByOne`). So a modified app cannot skip the check, or set the version to any number to hide a conflict.

## Examples

| Situation | Result |
|---|---|
| Two nurses move the same patient at once | One move and one history entry. The other nurse sees the conflict message. |
| A doctor changes the status while a nurse confirms a transfer | Also a conflict, although they change different fields: the nurse confirmed based on an old record. |
| The same nurse retries after a lost response | Not a conflict. The `eventId` already exists, so it counts as done (#34). This is checked before the version. |
| A doctor retries a status change after a lost response | Shown as a conflict if the first try had gone through. Refreshing shows the new status, and nothing is written twice. |

## Tests

- `firestore-tests/conflicts.test.js`: wrong versions are rejected, and two simultaneous transactions give one winner.
- `test/data/firestore_patient_repository_test.dart`: an old version throws `PatientConflict` and writes nothing.
- `test/features/patients/`: both dialogs show the conflict and offer a refresh.

Simultaneous taps on two real devices are acceptance test 8.
