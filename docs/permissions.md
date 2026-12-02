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
| Nurse | `currentLocation` | `currentLocation`, `locationUpdatedAt`, `lastUpdated`, `version` |
| Doctor | `status` | `status`, `lastUpdated`, `version` |

Any other field in the write (name, age, condition, status for a nurse, location for a doctor, ...) means the whole write is rejected.

## Not covered here (later issues)

- Whether the **values** are valid (real location, allowed status, server timestamps, version + 1): #18, #35
- Writing the history entry together with the transfer: #22. Until then, history is read-only for everyone.
- History can never be edited or deleted: #23

## Tests

`firestore-tests/permissions.test.js` has an allowed case for each role and a **rejected** case for every forbidden operation in the matrix. Run them with `npm run test:emulator` in `firestore-tests/` (see README).
