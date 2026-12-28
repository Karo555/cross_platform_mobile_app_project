"""UI-bypass demo (#20): shows that Firestore itself enforces the permissions.

Signs in as real test accounts and sends writes straight to Firestore's REST
API, without the app. Writes a role may make must succeed, and every forbidden
one must come back as PERMISSION_DENIED.

Each forbidden write is a correct one with ONE thing wrong, so the rejection
can only be about that thing. The allowed writes prove the requests are
well-formed: without them, "rejected" could just mean a broken script.

Only runs against the local emulators. Usage, from the project root:

    firebase emulators:start --only auth,firestore
    python tools/seed.py
    python tools/bypass_demo.py

Every patient change also updates the hospital totals (#92), so the writes
here do too.

It moves one test patient. Exit code 0 means everything went as expected.
"""

import json
import sys
import urllib.error
import urllib.request
import uuid

PROJECT_ID = "patient-tracker-cpma"
PASSWORD = "test1234"  # emulator test accounts, see tools/seed.py
PATIENT = "HPT-000002"

AUTH = ("http://127.0.0.1:9099/identitytoolkit.googleapis.com/v1/"
        "accounts:signInWithPassword?key=fake-api-key")
DATABASE = f"projects/{PROJECT_ID}/databases/(default)/documents"
FIRESTORE = f"http://127.0.0.1:8080/v1/{DATABASE}"

surprises = []


def send(url, body=None, token=None):
    """Sends a request. Returns (HTTP status, JSON answer)."""
    headers = {"Content-Type": "application/json"}
    if token:
        headers["Authorization"] = f"Bearer {token}"
    data = None if body is None else json.dumps(body).encode()
    request = urllib.request.Request(url, data=data, headers=headers)
    try:
        with urllib.request.urlopen(request, timeout=15) as response:
            return response.status, json.load(response)
    except urllib.error.HTTPError as error:
        return error.code, json.loads(error.read() or b"{}")
    except urllib.error.URLError as error:
        sys.exit(f"Cannot reach the emulators ({error.reason}). Are they running?")


def sign_in(email):
    """Signs in like the app does. Returns (uid, ID token)."""
    status, answer = send(AUTH, {"email": email, "password": PASSWORD,
                                 "returnSecureToken": True})
    if status != 200:
        sys.exit(f"Cannot sign in as {email}. Did you run tools/seed.py?")
    return answer["localId"], answer["idToken"]


def encode(value):
    """A Python value as Firestore's REST API writes it."""
    if isinstance(value, int):
        return {"integerValue": str(value)}
    return {"stringValue": value}


def write(path, fields, server_times=(), update_only=None):
    """One write. `server_times` are fields the server sets to its own clock."""
    result = {
        "update": {"name": f"{DATABASE}/{path}",
                   "fields": {k: encode(v) if not isinstance(v, dict) else v
                              for k, v in fields.items()}},
        "updateTransforms": [{"fieldPath": f, "setToServerValue": "REQUEST_TIME"}
                             for f in server_times],
    }
    if update_only:  # change only these fields of an existing document
        result["updateMask"] = {"fieldPaths": update_only}
        result["currentDocument"] = {"exists": True}
    return result


def stats_write(before, after, version, extra=0):
    """The totals update (#92) for one patient change, as the app sends it.

    `before` and `after` are (location, status). Discharged patients are not
    counted. `extra` adds that much more to the new department, to fake it.
    """
    changes = {}
    for (location, status), by in ((before, -1), (after, 1)):
        if status == "Discharged":
            continue
        for key in (f"byLocation.`{location}`", f"byStatus.`{status}`"):
            changes[key] = changes.get(key, 0) + by
    if extra:
        key = f"byLocation.`{after[0]}`"
        changes[key] = changes.get(key, 0) + extra
    last_change = {"mapValue": {"fields": {
        "patientId": encode(PATIENT), "version": encode(version)}}}
    return {
        "update": {"name": f"{DATABASE}/stats/hospital",
                   "fields": {"lastChange": last_change}},
        "updateMask": {"fieldPaths": ["lastChange"]},
        "currentDocument": {"exists": True},
        "updateTransforms": [{"fieldPath": key, "increment": encode(by)}
                             for key, by in changes.items() if by != 0],
    }


def commit(token, *writes):
    """Sends all writes as one atomic commit."""
    return send(f"{FIRESTORE}:commit", {"writes": list(writes)}, token)


def patient(token):
    """The patient's current location, status and version."""
    status, answer = send(f"{FIRESTORE}/patients/{PATIENT}", token=token)
    if status != 200:
        sys.exit(f"Cannot read {PATIENT}. Did you run tools/seed.py?")
    fields = answer["fields"]
    return (fields["currentLocation"]["stringValue"],
            fields["status"]["stringValue"],
            int(fields["version"]["integerValue"]))


def check(what, expect_allowed, answer):
    """Prints one result and remembers it if it is not the expected one."""
    status, body = answer
    reason = body.get("error", {}).get("status", "") if status != 200 else ""
    if status == 200:
        result = "ALLOWED"
    elif status == 403 and reason == "PERMISSION_DENIED":
        result = "REJECTED"
    else:
        result = f"ERROR {status} {reason}"
    as_expected = result == ("ALLOWED" if expect_allowed else "REJECTED")
    if not as_expected:
        surprises.append(what)
    print(f"  {'ok  ' if as_expected else 'FAIL'} {result:<9} {what}")


def main():
    nurse_uid, nurse = sign_in("nurse1@test.local")
    other_nurse_uid, _ = sign_in("nurse2@test.local")
    doctor_uid, doctor = sign_in("doctor1@test.local")
    norole_uid, norole = sign_in("norole1@test.local")
    _, receptionist = sign_in("receptionist1@test.local")

    def transfer(uid, name, entry_fields=None, patient_fields=None,
                 fake_time=False, extra_count=0):
        """The three writes of a correct transfer (patient, history entry,
        totals), with optional changes. The totals follow the changed
        patient, so only the changed thing is wrong."""
        location, status, version = patient(nurse)
        destination = "icu" if location != "icu" else "er"
        event = f"bypass-{uuid.uuid4()}"
        moved = {"currentLocation": destination, "version": version + 1,
                 "lastEventId": event, **(patient_fields or {})}
        entry = {"eventId": event, "patientId": PATIENT,
                 "fromLocation": location, "toLocation": destination,
                 "updatedBy": uid, "updatedByName": name,
                 **(entry_fields or {})}
        times = ["timestamp"]
        if fake_time:  # a time made up by the client
            entry["timestamp"] = {"timestampValue": "2020-01-01T00:00:00Z"}
            times = []
        after = (destination, moved.get("status", status))
        return event, (
            write(f"patients/{PATIENT}", moved,
                  ["locationUpdatedAt", "lastUpdated"], list(moved)),
            write(f"patients/{PATIENT}/history/{event}", entry, times),
            stats_write((location, status), after, version + 1, extra_count),
        )

    def status_change():
        """The two writes of a status change: patient and totals."""
        location, status, version = patient(nurse)
        new = "In Treatment" if status != "In Treatment" else "Admitted"
        return (
            write(f"patients/{PATIENT}", {"status": new, "version": version + 1},
                  ["lastUpdated"], ["status", "version"]),
            stats_write((location, status), (location, new), version + 1),
        )

    print("\nAllowed (proves the requests themselves are correct):")
    event, writes = transfer(nurse_uid, "Nora Nurse")
    check("nurse transfers a patient", True, commit(nurse, *writes))
    check("doctor changes a status", True, commit(doctor, *status_change()))
    entry_path = f"patients/{PATIENT}/history/{event}"

    print("\nReading without permission:")
    url = f"{FIRESTORE}/patients/{PATIENT}"
    check("nurse reads a patient (allowed)", True, send(url, token=nurse))
    check("signed out: read a patient", False, send(url))
    check("no role: read a patient", False, send(url, token=norole))

    print("\nThe wrong role:")
    check("nurse changes a status", False, commit(nurse, *status_change()))
    check("doctor transfers a patient", False,
          commit(doctor, *transfer(doctor_uid, "Dana Doctor")[1]))
    check("signed out: transfer a patient", False,
          commit(None, *transfer(nurse_uid, "Nora Nurse")[1]))

    print("\nMovement history:")
    for who, token in [("nurse", nurse), ("doctor", doctor)]:
        check(f"{who} edits an entry", False, commit(
            token, write(entry_path, {"toLocation": "er"}, (), ["toLocation"])))
        check(f"{who} deletes an entry", False, commit(
            token, {"delete": f"{DATABASE}/{entry_path}"}))
    moved, _, totals = transfer(nurse_uid, "Nora Nurse")[1]
    check("nurse moves a patient without a history entry", False,
          commit(nurse, moved, totals))

    print("\nGiving yourself a role:")
    check("nurse makes themselves a doctor", False, commit(
        nurse, write(f"users/{nurse_uid}", {"role": "doctor"}, (), ["role"])))
    check("no role: makes themselves a nurse", False, commit(
        norole, write(f"users/{norole_uid}", {"role": "nurse"}, (), ["role"])))

    print("\nFaking a transfer:")
    check("nurse makes up the time", False, commit(
        nurse, *transfer(nurse_uid, "Nora Nurse", fake_time=True)[1]))
    check("nurse blames another nurse", False, commit(
        nurse, *transfer(nurse_uid, "Nora Nurse",
                         entry_fields={"updatedBy": other_nurse_uid})[1]))
    check("nurse changes the status inside a transfer", False, commit(
        nurse, *transfer(nurse_uid, "Nora Nurse",
                         patient_fields={"status": "Discharged"})[1]))

    print("\nReceptionist (#92): the totals, nothing else:")
    stats_url = f"{FIRESTORE}/stats/hospital"
    check("receptionist reads the totals (allowed)", True,
          send(stats_url, token=receptionist))
    check("receptionist reads a patient", False, send(url, token=receptionist))
    check("receptionist transfers a patient", False,
          commit(receptionist, *transfer(nurse_uid, "Nora Nurse")[1]))
    check("receptionist changes the totals", False, commit(
        receptionist, stats_write(("er", "Admitted"), ("icu", "Admitted"), 1)))

    print("\nFaking the totals (#92):")
    moved, entry, _ = transfer(nurse_uid, "Nora Nurse")[1]
    check("nurse transfers without updating the totals", False,
          commit(nurse, moved, entry))
    check("nurse counts the patient twice", False, commit(
        nurse, *transfer(nurse_uid, "Nora Nurse", extra_count=1)[1]))
    check("nurse changes the totals without a patient change", False, commit(
        nurse, stats_write(("er", "Admitted"), ("icu", "Admitted"), 1)))

    if surprises:
        sys.exit(f"\n{len(surprises)} NOT as expected: " + "; ".join(surprises))
    print("\nEverything as expected: the backend enforces the permissions.")


if __name__ == "__main__":
    main()
