import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';

import '../models/history_entry.dart';
import '../models/hospital_totals.dart';
import '../models/location.dart';
import '../models/patient.dart';
import 'patient_repository.dart';

/// [PatientRepository] backed by Cloud Firestore, using the collections in
/// `docs/schema.md`.
///
/// Every `watch` method is a snapshot listener, so a change made on another
/// device reaches every open screen without a refresh (#16). The listener
/// stops when the stream's subscription is cancelled, which the
/// `autoDispose` providers do once no screen shows the data any more.
///
/// Writes run as transactions. A transaction needs the server, so a write
/// made offline fails instead of being queued (#32). It also means that
/// snapshots never carry a server timestamp that is still pending, so every
/// timestamp field can be read as required.
///
/// Every write also updates the hospital totals in `stats/hospital` (#92),
/// which receptionists see instead of patient records. The rules reject a
/// patient change without the matching totals update, and the other way
/// round.
class FirestorePatientRepository implements PatientRepository {
  FirestorePatientRepository(this._db, {required this._currentUid});

  final FirebaseFirestore _db;

  /// The signed-in user's ID, or null. A transfer records it as `updatedBy`;
  /// the rules check it against the auth token, so it cannot be faked.
  final String? Function() _currentUid;

  CollectionReference<Map<String, dynamic>> get _patients =>
      _db.collection('patients');

  DocumentReference<Map<String, dynamic>> get _stats =>
      _db.collection('stats').doc('hospital');

  /// Adds the totals update for one patient change to [transaction]. An
  /// update, not a set: if the seed never wrote the totals, the change fails
  /// instead of creating half of them.
  void _updateStats(
    Transaction transaction, {
    required String patientId,
    required int newVersion,
    required PatientCount before,
    required PatientCount after,
  }) {
    transaction.update(
      _stats,
      statsUpdate(
        patientId: patientId,
        newVersion: newVersion,
        before: before,
        after: after,
      ),
    );
  }

  @override
  Stream<List<Patient>> watchPatients() => _patients
      .orderBy('name')
      .snapshots()
      .map(
        (snapshot) => List.unmodifiable(
          // A malformed document is left out instead of failing the whole
          // list: one bad record must not hide every other patient.
          snapshot.docs.map(_patientOrNull).nonNulls,
        ),
      );

  @override
  Stream<Patient?> watchPatient(String patientId) {
    // An ID with a slash would address a different document, so it cannot
    // be a patient. Scanned IDs are validated in #15; this guards the route.
    if (patientId.isEmpty || patientId.contains('/')) {
      return Stream.value(null);
    }
    return _patients
        .doc(patientId)
        .snapshots()
        // Here a malformed document is an error, so the screen says it could
        // not load the patient instead of showing wrong data.
        .map((doc) => doc.exists ? patientFromFirestore(doc) : null);
  }

  @override
  Stream<List<Location>> watchLocations() => _db
      .collection('locations')
      .snapshots()
      .map(
        (snapshot) => List.unmodifiable(
          // Sorted here rather than in the query, so it needs no index
          // (docs/schema.md, Indexes).
          snapshot.docs.map(locationFromFirestore).toList()
            ..sort((a, b) => a.name.compareTo(b.name)),
        ),
      );

  @override
  Stream<List<HistoryEntry>> watchHistory(String patientId) {
    if (patientId.isEmpty || patientId.contains('/')) {
      return Stream.value(const []);
    }
    return _patients
        .doc(patientId)
        .collection('history')
        .orderBy('timestamp', descending: true)
        .snapshots()
        .map(
          (snapshot) =>
              List.unmodifiable(snapshot.docs.map(historyEntryFromFirestore)),
        );
  }

  /// The `stats/hospital` document (#92). The seed script creates it; if it
  /// is missing, this fails rather than showing zeros as if the hospital were
  /// empty.
  @override
  Stream<HospitalTotals> watchHospitalTotals() => _stats.snapshots().map(
    (doc) => doc.exists
        ? hospitalTotalsFromFirestore(doc)
        : throw StateError('No stats/hospital document. Run tools/seed.py.'),
  );

  /// Runs [write] as a transaction, and once more if the rules reject it.
  ///
  /// If two devices write at the same moment, the rules reject the second
  /// one with `permission-denied`, because its version is out of date by
  /// then. That looks the same as not being allowed to write at all. The
  /// second run reads the patient again and finds out which it was: either
  /// its own checks see the change, or the rules reject it again (#35).
  Future<void> _runTransaction(TransactionHandler<void> write) async {
    try {
      await _db.runTransaction(write);
    } on FirebaseException catch (e) {
      if (e.code != 'permission-denied') rethrow;
      await _db.runTransaction(write);
    }
  }

  @override
  Future<void> changeStatus(
    String patientId,
    PatientStatus status, {
    required int expectedVersion,
  }) {
    final ref = _patients.doc(patientId);
    return _runTransaction((transaction) async {
      final doc = await transaction.get(ref);
      if (!doc.exists) throw StateError('No patient with ID $patientId');
      final version = doc.data()?['version'];
      if (version is! int) {
        throw FormatException('Patient $patientId has no valid version');
      }
      // Someone changed the patient after the doctor confirmed (#35).
      if (version != expectedVersion) throw const PatientConflict();
      final before = _countOf(doc);
      // The fields listed for a status change in docs/schema.md. The
      // location and locationUpdatedAt stay as they are.
      transaction.update(ref, {
        'status': status.value,
        'lastUpdated': FieldValue.serverTimestamp(),
        'version': version + 1,
      });
      _updateStats(
        transaction,
        patientId: patientId,
        newVersion: version + 1,
        before: before,
        after: (location: before.location, status: status.value),
      );
    });
  }

  /// One client transaction, not a Cloud Function (#22): the Spark plan
  /// cannot deploy functions, and the security rules already check every
  /// field of the write (`hasNewHistoryEntry`, `isTransferEntry`).
  ///
  /// The rules accept the patient update only if the history entry named by
  /// `lastEventId` is created in the same write, and the entry only if it
  /// matches the patient before and after. So either both are written or
  /// neither is.
  @override
  Future<void> transferPatient({
    required String patientId,
    required String toLocation,
    required String eventId,
    required int expectedVersion,
  }) {
    final uid = _currentUid();
    if (uid == null) {
      return Future.error(StateError('Sign in before moving a patient'));
    }
    final patientRef = _patients.doc(patientId);
    final entryRef = patientRef.collection('history').doc(eventId);
    final userRef = _db.collection('users').doc(uid);

    return _runTransaction((transaction) async {
      // A transaction must do all its reads before its writes.
      // Order of checks from docs/schema.md:
      // 1. This eventId was already written: a retry of a transfer that went
      //    through, so report success and write nothing (#34).
      final entry = await transaction.get(entryRef);
      if (entry.exists) {
        // The same eventId for another destination is not a retry. Success
        // here would tell the nurse the patient moved when they did not.
        if (entry.data()?['toLocation'] != toLocation) {
          throw StateError('Event $eventId was already used for another move');
        }
        return;
      }

      final patient = await transaction.get(patientRef);
      if (!patient.exists) throw StateError('No patient with ID $patientId');
      final version = patient.data()?['version'];
      if (version is! int) {
        throw FormatException('Patient $patientId has no valid version');
      }
      // 2. Someone changed the patient after the nurse confirmed (#35).
      if (version != expectedVersion) throw const PatientConflict();

      // Read inside the transaction, not taken from the screen: this is
      // where the patient really is right now.
      final before = _countOf(patient);
      final fromLocation = before.location;
      // The rules require updatedByName to equal users/{uid}.displayName.
      final displayName = (await transaction.get(userRef))
          .data()?['displayName'];
      if (displayName is! String) {
        throw StateError('No users/$uid document with a displayName');
      }

      // 3. Both writes. Timestamps come from the server, the actor from the
      //    signed-in user; the rules reject anything else.
      transaction
        ..update(patientRef, {
          'currentLocation': toLocation,
          'locationUpdatedAt': FieldValue.serverTimestamp(),
          'lastUpdated': FieldValue.serverTimestamp(),
          'version': version + 1,
          'lastEventId': eventId,
        })
        ..set(entryRef, {
          'eventId': eventId,
          'patientId': patientId,
          'fromLocation': fromLocation,
          'toLocation': toLocation,
          'timestamp': FieldValue.serverTimestamp(),
          'updatedBy': uid,
          'updatedByName': displayName,
        });
      // 4. The totals, in the same write (#92). A discharged patient stays
      //    discharged, so only their location changes and no count moves.
      _updateStats(
        transaction,
        patientId: patientId,
        newVersion: version + 1,
        before: before,
        after: (location: toLocation, status: before.status),
      );
    });
  }
}

/// Where a patient is and their status: all the totals need to know.
typedef PatientCount = ({String location, String status});

/// Reads the location and status of a patient read in a transaction.
PatientCount _countOf(DocumentSnapshot<Map<String, dynamic>> doc) {
  final location = doc.data()?['currentLocation'];
  final status = doc.data()?['status'];
  if (location is! String || status is! String) {
    throw FormatException('Patient ${doc.id} has no valid location or status');
  }
  return (location: location, status: status);
}

/// The update of `stats/hospital` (#92) for one patient going from [before]
/// to [after], for `update` in the same transaction.
///
/// Same rule as `firestore.rules`: discharged patients are not counted. So
/// the patient's old department and status count one less, the new ones one
/// more, and a count that ends up unchanged is left out. The keys are field
/// paths such as `byStatus` > `In Treatment`, so only those counts change and
/// a name with a space or a dash needs no escaping.
/// `FieldValue.increment` adds to the stored number, so the app does not have
/// to read the totals, and changes to two different patients at the same
/// moment do not conflict. `lastChange` names this change; the rules check
/// that it matches the patient write.
@visibleForTesting
Map<Object, Object> statsUpdate({
  required String patientId,
  required int newVersion,
  required PatientCount before,
  required PatientCount after,
}) {
  final byLocation = <String, int>{};
  final byStatus = <String, int>{};
  void count(PatientCount patient, int by) {
    if (patient.status == PatientStatus.discharged.value) return;
    byLocation.update(patient.location, (n) => n + by, ifAbsent: () => by);
    byStatus.update(patient.status, (n) => n + by, ifAbsent: () => by);
  }

  count(before, -1);
  count(after, 1);

  return {
    for (final (field, counts) in [
      ('byLocation', byLocation),
      ('byStatus', byStatus),
    ])
      for (final MapEntry(:key, :value) in counts.entries)
        if (value != 0) FieldPath([field, key]): FieldValue.increment(value),
    'lastChange': {'patientId': patientId, 'version': newVersion},
  };
}

/// Reads a `patients/{patientId}` document. Throws [FormatException] if a
/// required field is missing or has the wrong type.
@visibleForTesting
Patient patientFromFirestore(DocumentSnapshot<Map<String, dynamic>> doc) {
  final data = doc.data() ?? const {};
  final status = PatientStatus.fromValue(data['status']);
  if (status == null) {
    throw FormatException(
      'Patient ${doc.id} has unknown status',
      data['status'],
    );
  }
  return Patient(
    patientId: doc.id,
    name: _field<String>(doc, 'name'),
    age: _field<int>(doc, 'age'),
    condition: _field<String>(doc, 'condition'),
    admissionDate: _field<Timestamp>(doc, 'admissionDate').toDate(),
    currentLocation: _field<String>(doc, 'currentLocation'),
    status: status,
    lastUpdated: _field<Timestamp>(doc, 'lastUpdated').toDate(),
    locationUpdatedAt: _field<Timestamp>(doc, 'locationUpdatedAt').toDate(),
    version: _field<int>(doc, 'version'),
  );
}

/// Reads the `stats/hospital` document (#92). Throws [FormatException] for a
/// count that is not a whole number or a status the app does not know, so
/// the dashboard shows an error instead of wrong numbers.
@visibleForTesting
HospitalTotals hospitalTotalsFromFirestore(
  DocumentSnapshot<Map<String, dynamic>> doc,
) {
  Map<String, int> counts(String field) {
    final map = _field<Map<String, dynamic>>(doc, field);
    return {
      for (final MapEntry(:key, :value) in map.entries)
        key: value is int
            ? value
            : throw FormatException('$field.$key is not a whole number', value),
    };
  }

  return HospitalTotals(
    byLocation: counts('byLocation'),
    byStatus: {
      for (final MapEntry(:key, :value) in counts('byStatus').entries)
        (PatientStatus.fromValue(key) ??
                (throw FormatException('Unknown status in byStatus', key))):
            value,
    },
  );
}

/// Reads a `locations/{locationId}` document.
@visibleForTesting
Location locationFromFirestore(DocumentSnapshot<Map<String, dynamic>> doc) =>
    Location(id: doc.id, name: _field<String>(doc, 'name'));

/// Reads a `patients/{patientId}/history/{eventId}` document.
@visibleForTesting
HistoryEntry historyEntryFromFirestore(
  DocumentSnapshot<Map<String, dynamic>> doc,
) => HistoryEntry(
  eventId: doc.id,
  patientId: _field<String>(doc, 'patientId'),
  fromLocation: _field<String>(doc, 'fromLocation'),
  toLocation: _field<String>(doc, 'toLocation'),
  timestamp: _field<Timestamp>(doc, 'timestamp').toDate(),
  updatedBy: _field<String>(doc, 'updatedBy'),
  updatedByName: _field<String>(doc, 'updatedByName'),
);

Patient? _patientOrNull(DocumentSnapshot<Map<String, dynamic>> doc) {
  try {
    return patientFromFirestore(doc);
  } on FormatException catch (e) {
    debugPrint('Skipping malformed patient ${doc.id}: $e');
    return null;
  }
}

T _field<T>(DocumentSnapshot<Map<String, dynamic>> doc, String name) {
  final value = doc.data()?[name];
  if (value is T) return value;
  throw FormatException(
    '${doc.reference.path} has no valid $name (expected $T)',
    value,
  );
}
