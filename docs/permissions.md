# Permissions (#17)

Permissions are enforced by the **backend**, in `firestore.rules`. The app also hides buttons a role may not use, but that is only for convenience: a modified app still gets rejected by Firestore.

## Matrix (from the spec, Sec. 3.5)

| Operation | Nurse | Doctor | No role / signed out |
|---|---|---|---|
| Read patients + history + locations | Yes | Yes | No |
| Update location (transfer) | Yes | No | No |
| Update status | No | Yes | No |
| Create or delete patients | No | No | No |
| Assign roles | No | No | No |
| Edit/delete movement history | No | No | No |

The role is the `role` custom claim on the ID token (`nurse` or `doctor`). Only the trusted seed script (`tools/seed.py`, #10) sets it. Any other value counts as no role.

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

## Tests

`firestore-tests/permissions.test.js` (#17), `validation.test.js` (#18) and `history.test.js` (#23) have an allowed case for each role and a **rejected** case for every forbidden operation in the matrix. Run them with `npm run test:emulator` in `firestore-tests/` (see README).
