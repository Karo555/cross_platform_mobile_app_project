# Permissions (#17)

Permissions are enforced by the **backend**, in `firestore.rules`. The app also hides buttons a role may not use, but that is only for convenience: a modified app still gets rejected by Firestore.

## Matrix (from the spec, Sec. 3.5)

| Operation | Nurse | Doctor | Receptionist (#92) | No role / signed out |
|---|---|---|---|---|
| Read patients + history | Yes | Yes | No | No |
| Read locations | Yes | Yes | Yes | No |
| Read the hospital totals (`stats/hospital`) | Yes | Yes | Yes | No |
| Update location (transfer) | Yes | No | No | No |
| Update status | No | Yes | No | No |
| Change the hospital totals directly | No | No | No | No |
| Create or delete patients | No | No | No | No |
| Assign roles | No | No | No | No |
| Edit/delete movement history | No | No | No | No |

The role is the `role` custom claim on the ID token (`nurse`, `doctor` or `receptionist`). Only the trusted seed script (`tools/seed.py`, #10) sets it. Any other value counts as no role.

A receptionist sees only the dashboard: the numbers per department and per status, never a patient record. Firestore can only allow or block a whole document, not single fields like `condition`, so the numbers are kept in a separate document instead of being counted from the patients. In the app, the router sends a receptionist to the dashboard from every other screen.

## How the rules check it

A patient update is compared with the stored document. `request.resource.data.diff(resource.data).affectedKeys()` gives the set of fields the write changes.

| Role | Must change | May change only |
|---|---|---|
| Nurse | `currentLocation` | `currentLocation`, `locationUpdatedAt`, `lastUpdated`, `version`, `lastEventId` |
| Doctor | `status` | `status`, `lastUpdated`, `version` |

Any other field in the write (name, age, condition, status for a nurse, location for a doctor, ...) means the whole write is rejected.

## Valid values (#18)

Even with the right role and the right fields, the write is rejected if a value is wrong:

| Check | Rule function | Applies to |
|---|---|---|
| Location exists as a `locations/{id}` document | `isKnownLocation` | nurse: `currentLocation` |
| Status is `Admitted`, `In Treatment`, `Ready for Discharge` or `Discharged` (exact spelling) | `isValidStatus` | doctor: `status` |
| Timestamps equal the server time (`request.time`), so the app must send `serverTimestamp()` | `isServerTime` | nurse: `locationUpdatedAt`, `lastUpdated`; doctor: `lastUpdated` |
| Patient document ID matches the format | `isValidPatientId` | every patient update |
| `version` is exactly the old version + 1 (#35, see [concurrency.md](concurrency.md)) | `raisesVersionByOne` | every patient update |

The ID format is a placeholder (`HPT-` + 6 capital letters or digits) until #8 decides it. Only `isValidPatientId` has to change then.

## Movement history (#23)

`patients/{id}/history/{eventId}` entries are a permanent record:

- **Create:** only a nurse, and only in the same atomic write that transfers that patient. The rules compare the patient before (`get`) and after (`getAfter`) the write: `fromLocation` must be where the patient was, `toLocation` where they go, and the version must go up by exactly one. An entry on its own is rejected.
- **Required:** a transfer without its entry is rejected too (#22). The patient's `lastEventId` must name an entry that did not exist before the write and exists after it, and only that entry is accepted. So one transfer makes exactly one entry.
- **Honest fields:** exactly the 7 schema fields, `eventId` = document ID, `timestamp` = server time, `updatedBy` = the signed-in uid, `updatedByName` = their `users/{uid}.displayName`.
- **Update / delete:** never, for anyone. Not even inside a transfer (writing to an existing `eventId` counts as an update).

The app side (the transaction that writes both) is `FirestorePatientRepository.transferPatient` (#22).

## Hospital totals (#92)

`stats/hospital` holds the patients per department and per status ([schema.md](schema.md#statshospital)). It uses the same pairing as the history entry:

- **Patient side** (`updatesStats`): a transfer or status change is accepted only if the same write updates the totals, with `lastChange` = this patient and their new version.
- **Totals side** (`isStatsUpdate`): an update is accepted only if the numbers move exactly as the patient named in `lastChange` moves in this write. The rules compare the patient before (`get`) and after (`getAfter`): the old department and status −1 and the new ones +1 if the patient is counted, nothing else. Discharged patients are not counted, so a discharge removes them, re-admitting adds them back, and moving a discharged patient changes no number.
- **Never:** create, delete or replace the document, add other fields, or change a number without the matching patient change. Only the seed script writes the starting numbers.

So nobody can fake the totals, and they can't drift away from the patients. The app adds and subtracts with `FieldValue.increment` (`statsUpdate` in `FirestorePatientRepository`), so it never has to read the totals, and two changes to different patients at the same moment don't conflict.

One harmless gap: a nurse or doctor may write the totals document with no number changed (only `lastChange`). It changes nothing anyone sees, and blocking it would need another rule.

## Tests

`firestore-tests/permissions.test.js` (#17), `validation.test.js` (#18), `history.test.js` (#23) and `stats.test.js` (#92) have an allowed case for each role and a **rejected** case for every forbidden operation in the matrix. Every patient change in the tests also sends the correct totals update (`stats_helper.js`), so a write that should be rejected is rejected for the reason the test is about. `stats.test.js` checks both directions of that. Run them with `npm run test:emulator` in `firestore-tests/` (see README).
