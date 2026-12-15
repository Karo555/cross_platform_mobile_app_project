# Acceptance test plan and results

The eight acceptance tests from the spec (Sec. 10), one test case each, with
steps, expected result and a pass/fail record per platform. Written for #36;
filled in while running #37, finalized in #43.

Every run records the device model and OS version, because NFC and camera
behaviour differ per device and "it worked on my phone" is not evidence.

## Summary

Fill one row per platform per test. `-` means not run yet.

| Test | What it proves | iOS | Android |
|---|---|---|---|
| AT-1 | Scan NFC or QR opens the right patient record | - | - |
| AT-2 | Nurse transfers a patient; the other device sees it live | - | - |
| AT-3 | Movement history is complete and chronological | - | - |
| AT-4 | Doctor changes status; location is untouched | - | - |
| AT-5 | Role permissions hold in the backend, not just the UI | - | - |
| AT-6 | Malformed and unknown identifiers are handled | - | - |
| AT-7 | Offline: read-only from cache, writes blocked, indicator shown | - | - |
| AT-8 | Concurrent and repeated transfers stay consistent | - | - |

## Devices used

Copy the model and OS version into every result row below. Keep
[devices.md](devices.md) in step with this table.

| Platform | Device | Model | OS version | NFC | Tester |
|---|---|---|---|---|---|
| Android | Samsung Galaxy S24 | SM-S921B | Android 15 (API 35) | Yes | Akash |
| iOS | iPhone 13 | _fill in_ | _fill in_ | Yes | Karolina |

## Preconditions for every test

1. Backend seeded with `tools/seed.py` (see its header for emulator vs
   `--cloud`). That gives 15 patients `HPT-000001`–`HPT-000015`, the seven
   locations `er`, `ward-a`, `ward-b`, `icu`, `radiology`, `laboratory`,
   `surgery`, and these accounts:

   | Email | Name | Role |
   |---|---|---|
   | `nurse1@test.local` | Nora Nurse | nurse |
   | `nurse2@test.local` | Ned Nurse | nurse |
   | `doctor1@test.local` | Dana Doctor | doctor |
   | `doctor2@test.local` | Dev Doctor | doctor |
   | `norole1@test.local` | Rory Norole | none |

   The emulator password is in `tools/seed.py`. For `--cloud` it comes from
   `SEED_PASSWORD`.
2. NFC tags and QR codes prepared per #8: one tag and one printed code per test
   patient, plus a malformed tag and a tag holding a well-formed but unknown ID.
3. Both devices on the same backend, and built so they actually use it:

   | Backend | Build |
   |---|---|
   | Emulator | debug build with `--dart-define=USE_FIRESTORE_DATA=true`, plus the `EMULATOR_HOST` for that device (see [Point the app at the emulators](../README.md#point-the-app-at-the-emulators)) |
   | Cloud | release or profile build with `--dart-define=USE_FIRESTORE_DATA=true`, after the rules are deployed |

   Both halves matter. `initFirebase()` connects to the emulators only in a
   debug build, so a release or profile build always talks to the real project.
   And `USE_FIRESTORE_DATA` is off by default, so without it each device serves
   its own in-memory demo data: AT-2 and AT-8 would fail, and other tests could
   pass without the backend being involved at all.

   Do not hot-reload during a run. `--dart-define` values are fixed at build
   time, so a reload keeps the old ones.
4. Re-seed with `python tools/seed.py --reset` between runs where a test writes
   data, so locations, patient versions and history start from a known state.
   Plain `tools/seed.py` keeps existing patients, so the previous run's
   transfers, versions and history would carry over. The exception is AT-3,
   which reads the history AT-2 produced: do not re-seed between those two.

---

## AT-1 Scan to open a patient record

NFC and QR are two input methods for the same lookup. Covers #13, #14, #15, #25.

**Preconditions**: signed in as `nurse1@test.local`. NFC tag and printed QR code
for `HPT-000005` (Elif Fictional, Radiology, In Treatment) at hand.

**Steps**

1. From the patient list, start an NFC scan.
2. Hold the `HPT-000005` tag to the phone.
3. Note which screen opens and which patient it shows.
4. Go back to the list and start a QR scan.
5. Scan the printed `HPT-000005` code.
6. Compare the screen with step 3.
7. On the Android device, turn NFC off in system settings and start an NFC scan
   again.
8. Start an NFC scan and dismiss it without presenting a tag (on iOS, dismiss
   the system sheet).

**Expected result**

- Steps 2 and 5 both open the patient details of `HPT-000005`, the same route
  and the same content.
- Details show name, age, condition, admission date, last recorded location
  (Radiology) with its update time, and status, worded as the last *recorded*
  location rather than live tracking.
- Scanning only reads: the patient's `version`, `currentLocation` and `status`
  are unchanged afterwards, and no history entry appears.
- Step 7 explains that NFC is unavailable and offers QR scanning instead.
- Step 8 returns to the previous screen with no error dialog.

**Results**

| Platform | Device | OS version | Date | Tester | Result | Notes |
|---|---|---|---|---|---|---|
| iOS | | | | | - | |
| Android | | | | | - | |

---

## AT-2 Nurse transfers a patient, the other device sees it live

The core workflow and the live-sync requirement in one test. Covers #21, #22,
#26, #29.

**Preconditions**: iOS and Android side by side. iOS signed in as
`nurse1@test.local`, Android as `nurse2@test.local`. Both on the patient list.
Target patient `HPT-000001` (Alma Example, Surgery).

**Steps**

1. On iOS, open `HPT-000001` and start a transfer.
2. Check the destination list.
3. Pick `ICU` and read the confirmation dialog.
4. Confirm, and watch the Android device without touching it.
5. Note the time between confirming on iOS and the row changing on Android.
6. Repeat steps 1–5 in the other direction: on Android, transfer the same
   patient ICU → Ward A and observe iOS. Not ICU again — the patient is already
   there after step 4, and the destination list leaves out the current location.

**Expected result**

- The destination list shows the seeded locations by display name and excludes
  the patient's current location.
- The confirmation dialog names the patient and the direction: Surgery → ICU
  on iOS, then ICU → Ward A on Android.
- The confirm button is disabled while the request is in flight, and success is
  shown only after the backend acknowledges.
- On the observing device, the list row and the open details screen update to
  the new location without any manual refresh or app restart, and
  `locationUpdatedAt` shows the new time.
- Latency noted in the Notes column for both directions (#29 asks for it).
- Exactly one new history entry per transfer, so two after step 6.

**Results**

| Platform | Device | OS version | Date | Tester | Result | Latency | Notes |
|---|---|---|---|---|---|---|---|
| iOS → Android | | | | | - | | |
| Android → iOS | | | | | - | | |

---

## AT-3 Movement history

Covers #23, #24.

**Preconditions**: run straight after AT-2 with no re-seed in between, so
`HPT-000001` still carries both of its transfers (Surgery → ICU, then
ICU → Ward A).

**Steps**

1. Open `HPT-000001` and go to its movement history.
2. Read the order and the fields of the entries.
3. Compare the newest entry with the patient's current location.
4. Open the history of `HPT-000011` (Kira Invented), which has no transfers.

**Expected result**

- Newest first.
- Every entry shows previous location, destination, server timestamp and the
  name of the nurse who did it.
- The newest entry's destination equals the patient's `currentLocation`.
- `HPT-000011` shows the empty state, not an error and not a blank screen.

**Results**

| Platform | Device | OS version | Date | Tester | Result | Notes |
|---|---|---|---|---|---|---|
| iOS | | | | | - | |
| Android | | | | | - | |

---

## AT-4 Doctor changes status

Status and location are separate fields, and `Discharged` is a status. Covers
#19.

**Preconditions**: signed in as `doctor1@test.local`. Patient `HPT-000006`
(Felix Dummy, Ward B, Ready for Discharge).

**Steps**

1. Open `HPT-000006` and note its location and status.
2. Open the status picker and check the available values.
3. Pick `Discharged` and confirm.
4. Re-check the location, the location update time and the history.
5. Check whether a transfer action is offered anywhere on this screen.

**Expected result**

- The picker offers exactly `Admitted`, `In Treatment`, `Ready for Discharge`,
  `Discharged`, and asks for explicit confirmation.
- Success appears only after the backend confirms.
- Status becomes `Discharged`; `currentLocation` stays `ward-b` and
  `locationUpdatedAt` is unchanged; no history entry is created.
- No transfer action is available to a doctor.

**Results**

| Platform | Device | OS version | Date | Tester | Result | Notes |
|---|---|---|---|---|---|---|
| iOS | | | | | - | |
| Android | | | | | - | |

---

## AT-5 Permissions are enforced in the backend

Hiding a button is convenience; the rules are the control. Covers #17, #18,
#20, and the UI-bypass request in #44.

**Preconditions**: the rules test suite in `firestore-tests/` and the manual
bypass script from #20 ready. One device signed in as `norole1@test.local`.

**Steps**

1. Sign in as `norole1@test.local` and try to reach the patient list.
2. Sign in as `nurse1@test.local` and confirm no status action is offered; as
   `doctor1@test.local`, that no transfer action is offered.
3. Run `npm run test:emulator` in `firestore-tests/`.
4. Run the bypass script: with a nurse ID token, send a direct REST write that
   changes `status` on `HPT-000002`.
5. With a doctor token, send a direct REST write that changes `currentLocation`.
6. With a nurse token, try to edit and then delete an existing history entry.
7. With a nurse token, try to write `role` into the signed-in user's own
   `users/{uid}` document.
8. With a nurse token, send a transfer write carrying a client-chosen timestamp
   and an `updatedBy` belonging to another user.

**Expected result**

- Step 1 shows the no-access screen and reads nothing.
- Step 2: each role sees only its own action.
- Step 3 passes, including a rejected case for every forbidden row of the matrix
  in [permissions.md](permissions.md).
- Steps 4–8 are all rejected by Firestore with permission-denied, with the app
  uninvolved. This is the evidence that the matrix is enforced server-side.

**Results**

| Platform / target | Device | OS version | Date | Tester | Result | Notes |
|---|---|---|---|---|---|---|
| iOS (UI part) | | | | | - | |
| Android (UI part) | | | | | - | |
| Rules suite + bypass script | n/a | n/a | | | - | |

---

## AT-6 Malformed and unknown identifiers

Covers #15, #18.

**Preconditions**: signed in as `nurse1@test.local`. A malformed tag or code
(for example `HELLO`), and a well-formed but unseeded ID (`HPT-999999`).

`HPT-999999` is well-formed only under the placeholder format in `tools/seed.py`
(`HPT-` plus six characters). If #8 settles on a different one, replace it with
an unseeded ID in that format, or this test checks the malformed path twice.

**Steps**

1. Scan the malformed identifier by NFC.
2. Scan the same malformed identifier by QR.
3. Scan `HPT-999999`.
4. Scan an empty tag, or one holding only whitespace.
5. Watch the backend: check whether steps 1, 2 and 4 produced any query.

**Expected result**

- Malformed and empty identifiers give a clear message and no backend query at
  all; the parser rejects them before the lookup.
- `HPT-999999` passes the format check, queries the backend and shows the
  "patient not found" state.
- Both paths use the shared `LoadingState` / `EmptyState` / `ErrorState` widgets,
  and the error state offers retry.
- Nothing is written in any of these cases.

**Results**

| Platform | Device | OS version | Date | Tester | Result | Notes |
|---|---|---|---|---|---|---|
| iOS | | | | | - | |
| Android | | | | | - | |

---

## AT-7 Offline behaviour

Read-only viewing from cache, no silent write queuing. Covers #30, #31, #32, and
the airplane-mode part of #44.

**Preconditions**: signed in as `nurse1@test.local`, online, with
`HPT-000004` (Dario Mock, ICU) opened once so it is cached.

Step 6 needs a patient that is *not* cached, and that takes a second device
state: a fresh install, signed in, put offline before the patient list ever
loads. The list streams the whole `patients` collection, so a single look at it
caches all 15 patients, `HPT-000012` included — opening it would then succeed
from cache. Run steps 1–5 and 7–8 on the normal install and step 6 on the fresh
one.

**Steps**

1. Turn on airplane mode.
2. Check for the offline indicator.
3. Open `HPT-000004` from the list.
4. Look for the stale-data marking and the last-sync time.
5. Try to start a transfer.
6. On the fresh install described above — signed in, offline before the list
   loaded — open the app and try to reach `HPT-000012`.
7. Start a transfer while still online, and switch to airplane mode during the
   write.
8. Turn airplane mode off, wait, then re-check the patient and its history.

**Expected result**

- The offline banner appears in step 2 and disappears after step 8.
- Step 3 shows the cached record; step 4 marks it as possibly stale with a
  last-sync time.
- Step 5: transfer and status actions are disabled with an explanation, not
  queued.
- Step 6 explains that connectivity is required, because nothing for that
  patient is in the cache.
- Step 7 fails visibly, and step 8 shows no ghost write: no late location change
  and no extra history entry.

**Results**

| Platform | Device | OS version | Date | Tester | Result | Notes |
|---|---|---|---|---|---|---|
| iOS | | | | | - | |
| Android | | | | | - | |

---

## AT-8 Concurrency and repeated taps

Covers #34, #35.

**Preconditions**: both devices online, iOS as `nurse1@test.local`, Android as
`nurse2@test.local`, both with `HPT-000010` (Jonas Notreal, Ward A) open. Note
its `version` before each part.

**Steps**

1. On iOS, open the transfer confirmation for Ward A → ICU. On Android, open
   Ward A → Radiology for the same patient.
2. Confirm both as close to simultaneously as possible.
3. Read both screens, then the patient's location, version and history.
4. Re-seed with `python tools/seed.py --reset`. On one device, open a transfer
   confirmation and double-tap confirm as fast as possible.
5. Check the history entry count.
6. Re-seed with `python tools/seed.py --reset`. Start a transfer, force a
   timeout (airplane mode right after confirming, then back online), and retry
   from the error state.
7. Check the history entry count and the patient's location again.

**Expected result**

- Step 3: exactly one transfer succeeds. The other shows a conflict message and
  offers to refresh the record. `currentLocation` matches the newest history
  entry, `version` went up by exactly 1, and there is exactly one new entry.
- Step 5: exactly one history entry. The confirm button is disabled during
  submission, so the second tap does nothing.
- Step 7: exactly one history entry. The retry reuses the same `eventId`, so the
  backend treats it as the same transfer and reports success rather than
  creating a duplicate or a conflict.

**Results**

| Platform | Device | OS version | Date | Tester | Result | Notes |
|---|---|---|---|---|---|---|
| Simultaneous (iOS + Android) | | | | | - | |
| Double-tap, iOS | | | | | - | |
| Double-tap, Android | | | | | - | |
| Retry after timeout, iOS | | | | | - | |
| Retry after timeout, Android | | | | | - | |

---

## Bugs found

One row per failure, each with its own issue (#37).

| Test | Platform | Issue | Summary | Status |
|---|---|---|---|---|
| | | | | |

## Known limitations

Filled in during #37 and finalized in #43. Record anything the spec asks for
that the app does not do, or does only under conditions worth naming, with the
reason.

| Area | Limitation | Reason |
|---|---|---|
| | | |
