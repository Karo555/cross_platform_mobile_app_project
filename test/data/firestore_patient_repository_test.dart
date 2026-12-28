import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:patient_tracker/data/models/patient.dart';
import 'package:patient_tracker/data/repositories/firestore_patient_repository.dart';
import 'package:patient_tracker/data/repositories/patient_repository.dart';
import 'package:patient_tracker/features/patients/providers.dart';

final _movedAt = DateTime.utc(2026, 11, 3, 14, 5);

/// A `patients/{patientId}` document as `docs/schema.md` describes it.
Map<String, dynamic> _patientDoc({
  String patientId = 'HPT-TEST01',
  String name = 'Test Patient 01',
  String location = 'ward-a',
  String status = 'In Treatment',
  int version = 1,
}) => {
  'patientId': patientId,
  'name': name,
  'age': 54,
  'condition': 'Observation',
  'admissionDate': Timestamp.fromDate(DateTime.utc(2026, 11, 2, 8, 30)),
  'currentLocation': location,
  'status': status,
  'lastUpdated': Timestamp.fromDate(_movedAt),
  'locationUpdatedAt': Timestamp.fromDate(_movedAt),
  'version': version,
};

Map<String, dynamic> _historyDoc(
  String eventId, {
  required DateTime at,
  String from = 'er',
  String to = 'ward-a',
}) => {
  'eventId': eventId,
  'patientId': 'HPT-TEST01',
  'fromLocation': from,
  'toLocation': to,
  'timestamp': Timestamp.fromDate(at),
  'updatedBy': 'nurse-uid-1',
  'updatedByName': 'Test Nurse',
};

/// Rejects the first transaction like the rules do, after [onDenied] has
/// changed the data: what the slower of two devices experiences (#35).
class _DeniedOnceFirestore extends FakeFirebaseFirestore {
  Future<void> Function()? onDenied;
  int transactions = 0;

  @override
  Future<T> runTransaction<T>(
    TransactionHandler<T> transactionHandler, {
    Duration timeout = const Duration(seconds: 30),
    int maxAttempts = 5,
  }) async {
    transactions++;
    if (onDenied case final change?) {
      onDenied = null;
      await change();
      throw FirebaseException(
        plugin: 'cloud_firestore',
        code: 'permission-denied',
      );
    }
    return super.runTransaction(
      transactionHandler,
      timeout: timeout,
      maxAttempts: maxAttempts,
    );
  }
}

void main() {
  late FakeFirebaseFirestore db;
  late FirestorePatientRepository repository;

  setUp(() async {
    db = FakeFirebaseFirestore();
    repository = FirestorePatientRepository(
      db,
      currentUid: () => 'nurse-uid-1',
    );
    // Every write also updates the totals (#92), which the seed creates.
    await db.doc('stats/hospital').set({
      'byLocation': <String, int>{},
      'byStatus': <String, int>{},
    });
  });

  DocumentReference<Map<String, dynamic>> patientRef([
    String id = 'HPT-TEST01',
  ]) => db.collection('patients').doc(id);

  group('watchPatient', () {
    test('reads every field of the document', () async {
      await patientRef().set(_patientDoc(status: 'Ready for Discharge'));

      final patient = await repository.watchPatient('HPT-TEST01').first;

      expect(patient, isNotNull);
      expect(patient!.patientId, 'HPT-TEST01');
      expect(patient.name, 'Test Patient 01');
      expect(patient.age, 54);
      expect(patient.condition, 'Observation');
      expect(patient.admissionDate.toUtc(), DateTime.utc(2026, 11, 2, 8, 30));
      expect(patient.currentLocation, 'ward-a');
      expect(patient.status, PatientStatus.readyForDischarge);
      expect(patient.lastUpdated.toUtc(), _movedAt);
      expect(patient.locationUpdatedAt.toUtc(), _movedAt);
      expect(patient.version, 1);
    });

    test('emits again after every change, without a new read', () async {
      // The details screen relies on this to update live (#16).
      await patientRef().set(_patientDoc());
      final emitted = repository.watchPatient('HPT-TEST01');

      final expectation = expectLater(
        emitted.map((p) => p?.currentLocation),
        emitsInOrder(['ward-a', 'radiology', null]),
      );
      await Future<void>.delayed(Duration.zero);
      await patientRef().update({'currentLocation': 'radiology'});
      await Future<void>.delayed(Duration.zero);
      await patientRef().delete();

      await expectation;
    });

    test('emits null for an unknown ID', () async {
      expect(await repository.watchPatient('HPT-NOPE').first, isNull);
    });

    test('emits null for an ID that would address another path', () async {
      await db
          .collection('patients')
          .doc('HPT-TEST01')
          .collection('history')
          .doc('e1')
          .set(_historyDoc('e1', at: _movedAt));

      expect(
        await repository.watchPatient('HPT-TEST01/history/e1').first,
        isNull,
      );
      expect(await repository.watchPatient('').first, isNull);
    });

    test('fails for a malformed document instead of guessing', () async {
      await patientRef().set(_patientDoc(status: 'Somewhere'));

      expect(
        repository.watchPatient('HPT-TEST01').first,
        throwsA(isA<FormatException>()),
      );
    });
  });

  group('watchPatients', () {
    test('orders patients by name', () async {
      await patientRef('HPT-B').set(_patientDoc(patientId: 'HPT-B', name: 'B'));
      await patientRef('HPT-A').set(_patientDoc(patientId: 'HPT-A', name: 'A'));

      final patients = await repository.watchPatients().first;

      expect(patients.map((p) => p.name), ['A', 'B']);
    });

    test('leaves out a malformed patient but keeps the others', () async {
      await patientRef('HPT-A').set(_patientDoc(patientId: 'HPT-A', name: 'A'));
      await patientRef('HPT-B')
          .set(_patientDoc(patientId: 'HPT-B', name: 'B')..remove('version'));

      final patients = await repository.watchPatients().first;

      expect(patients.map((p) => p.patientId), ['HPT-A']);
    });
  });

  test('watchLocations reads the ID and name, ordered by name', () async {
    await db.collection('locations').doc('ward-a').set({'name': 'Ward A'});
    await db.collection('locations').doc('er').set({'name': 'Emergency'});

    final locations = await repository.watchLocations().first;

    expect(locations.map((l) => (l.id, l.name)), [
      ('er', 'Emergency'),
      ('ward-a', 'Ward A'),
    ]);
  });

  test('watchHistory lists one patient\'s transfers, newest first', () async {
    final history = patientRef().collection('history');
    await history.doc('old').set(_historyDoc('old', at: _movedAt));
    await history
        .doc('new')
        .set(
          _historyDoc(
            'new',
            at: _movedAt.add(const Duration(hours: 1)),
            from: 'ward-a',
            to: 'radiology',
          ),
        );
    await patientRef('HPT-OTHER')
        .collection('history')
        .doc('other')
        .set(_historyDoc('other', at: _movedAt));

    final entries = await repository.watchHistory('HPT-TEST01').first;

    expect(entries.map((e) => e.eventId), ['new', 'old']);
    expect(entries.first.fromLocation, 'ward-a');
    expect(entries.first.toLocation, 'radiology');
    expect(entries.first.updatedByName, 'Test Nurse');
  });

  group('changeStatus', () {
    test('changes only status, lastUpdated and version', () async {
      await patientRef().set(_patientDoc(version: 4));

      await repository.changeStatus(
        'HPT-TEST01',
        PatientStatus.discharged,
        expectedVersion: 4,
      );
      final data = (await patientRef().get()).data()!;

      expect(data['status'], 'Discharged');
      expect(data['version'], 5);
      expect(data['lastUpdated'], isNot(Timestamp.fromDate(_movedAt)));
      // Discharged is a status, not a location (docs/schema.md).
      expect(data['currentLocation'], 'ward-a');
      expect(data['locationUpdatedAt'], Timestamp.fromDate(_movedAt));
    });

    test('a stale version throws PatientConflict and writes nothing', () async {
      await patientRef().set(_patientDoc(version: 4));

      await expectLater(
        repository.changeStatus(
          'HPT-TEST01',
          PatientStatus.discharged,
          expectedVersion: 3,
        ),
        throwsA(isA<PatientConflict>()),
      );
      final data = (await patientRef().get()).data()!;
      expect(data['status'], 'In Treatment');
      expect(data['version'], 4);
    });

    test('fails for an unknown patient and writes nothing', () async {
      await expectLater(
        repository.changeStatus(
          'HPT-NOPE',
          PatientStatus.admitted,
          expectedVersion: 1,
        ),
        throwsStateError,
      );
      expect((await patientRef('HPT-NOPE').get()).exists, isFalse);
    });
  });

  group('transferPatient (#22)', () {
    setUp(() async {
      await patientRef().set(_patientDoc(version: 3));
      await db.doc('users/nurse-uid-1').set({
        'displayName': 'Test Nurse',
        'role': 'nurse',
      });
    });

    Future<void> transfer({
      String to = 'icu',
      String eventId = 'event-1',
      int expectedVersion = 3,
    }) => repository.transferPatient(
      patientId: 'HPT-TEST01',
      toLocation: to,
      eventId: eventId,
      expectedVersion: expectedVersion,
    );

    Future<Map<String, dynamic>?> entry(String eventId) async =>
        (await patientRef().collection('history').doc(eventId).get()).data();

    Future<List<String>> historyIds() async =>
        (await patientRef().collection('history').get()).docs
            .map((d) => d.id)
            .toList();

    test('moves the patient and writes one history entry', () async {
      await transfer();

      final patient = (await patientRef().get()).data()!;
      expect(patient['currentLocation'], 'icu');
      expect(patient['version'], 4);
      expect(patient['lastEventId'], 'event-1');
      expect(patient['locationUpdatedAt'], isNot(Timestamp.fromDate(_movedAt)));
      // A transfer never touches the status (docs/schema.md).
      expect(patient['status'], 'In Treatment');

      final written = (await entry('event-1'))!;
      expect(written['eventId'], 'event-1');
      expect(written['patientId'], 'HPT-TEST01');
      expect(written['fromLocation'], 'ward-a');
      expect(written['toLocation'], 'icu');
      expect(written['timestamp'], isA<Timestamp>());
      expect(written['updatedBy'], 'nurse-uid-1');
      expect(written['updatedByName'], 'Test Nurse');
    });

    test('a retry with the same eventId succeeds and writes nothing', () async {
      await transfer();
      // The first response was lost, so the app retries. The patient is
      // now version 4, but that must not look like a conflict (#34).
      await transfer();

      expect((await patientRef().get()).data()!['version'], 4);
      expect(await historyIds(), ['event-1']);
    });

    test('the same eventId for another destination fails', () async {
      await transfer();

      await expectLater(transfer(to: 'er'), throwsStateError);

      expect((await patientRef().get()).data()!['currentLocation'], 'icu');
      expect(await historyIds(), ['event-1']);
    });

    test('a stale version throws PatientConflict and writes nothing', () async {
      await expectLater(
        transfer(expectedVersion: 2),
        throwsA(isA<PatientConflict>()),
      );
      expect((await patientRef().get()).data()!['currentLocation'], 'ward-a');
      expect(await historyIds(), isEmpty);
    });

    test('fromLocation is read from the patient, not the app', () async {
      await transfer();
      await transfer(to: 'er', eventId: 'event-2', expectedVersion: 4);

      expect((await entry('event-2'))!['fromLocation'], 'icu');
    });

    test('fails when nobody is signed in', () async {
      final signedOut = FirestorePatientRepository(db, currentUid: () => null);
      await expectLater(
        signedOut.transferPatient(
          patientId: 'HPT-TEST01',
          toLocation: 'icu',
          eventId: 'event-1',
          expectedVersion: 3,
        ),
        throwsStateError,
      );
      expect(await historyIds(), isEmpty);
    });

    test('fails for an unknown patient and writes nothing', () async {
      await expectLater(
        repository.transferPatient(
          patientId: 'HPT-NOPE',
          toLocation: 'icu',
          eventId: 'event-1',
          expectedVersion: 1,
        ),
        throwsStateError,
      );
      expect((await patientRef('HPT-NOPE').get()).exists, isFalse);
    });
  });

  group('rejected by the rules (#35)', () {
    late _DeniedOnceFirestore denied;

    setUp(() async {
      denied = _DeniedOnceFirestore();
      repository = FirestorePatientRepository(
        denied,
        currentUid: () => 'nurse-uid-1',
      );
      await denied.doc('patients/HPT-TEST01').set(_patientDoc(version: 3));
      await denied.doc('users/nurse-uid-1').set({'displayName': 'Test Nurse'});
    });

    Future<void> transfer() => repository.transferPatient(
      patientId: 'HPT-TEST01',
      toLocation: 'icu',
      eventId: 'event-1',
      expectedVersion: 3,
    );

    test('because another device was faster: a conflict', () async {
      denied.onDenied = () => denied.doc('patients/HPT-TEST01').update({
        'currentLocation': 'er',
        'version': 4,
      });

      await expectLater(transfer(), throwsA(isA<PatientConflict>()));

      final patient = (await denied.doc('patients/HPT-TEST01').get()).data()!;
      expect(patient['currentLocation'], 'er');
    });

    test('because this transfer already went through: success', () async {
      denied.onDenied = () => denied
          .doc('patients/HPT-TEST01/history/event-1')
          .set(_historyDoc('event-1', at: _movedAt, to: 'icu'));

      await transfer();

      final patient = (await denied.doc('patients/HPT-TEST01').get()).data()!;
      expect(patient['version'], 3); // nothing written twice
    });

    test('is tried only once more', () async {
      Future<void> denyAgain() async => denied.onDenied = denyAgain;
      denied.onDenied = denyAgain;

      await expectLater(transfer(), throwsA(isA<FirebaseException>()));
      expect(denied.transactions, 2);
    });
  });

  group('hospital totals (#92)', () {
    // HPT-TEST01 in ward-a, In Treatment, plus two others not in this test.
    setUp(() async {
      await db.doc('stats/hospital').set({
        'byLocation': {'ward-a': 2, 'icu': 1},
        'byStatus': {'In Treatment': 2, 'Admitted': 1},
        'lastChange': {'patientId': 'seed', 'version': 0},
      });
      await db.doc('users/nurse-uid-1').set({'displayName': 'Test Nurse'});
    });

    Future<Map<String, dynamic>> stats() async =>
        (await db.doc('stats/hospital').get()).data()!;

    test(
      'a transfer moves one count from the old to the new department',
      () async {
        await patientRef().set(_patientDoc(version: 3));

        await repository.transferPatient(
          patientId: 'HPT-TEST01',
          toLocation: 'icu',
          eventId: 'event-1',
          expectedVersion: 3,
        );

        expect(await stats(), {
          'byLocation': {'ward-a': 1, 'icu': 2},
          'byStatus': {'In Treatment': 2, 'Admitted': 1},
          'lastChange': {'patientId': 'HPT-TEST01', 'version': 4},
        });
      },
    );

    test('a status change moves one count between statuses', () async {
      await patientRef().set(_patientDoc(version: 3));

      await repository.changeStatus(
        'HPT-TEST01',
        PatientStatus.readyForDischarge,
        expectedVersion: 3,
      );

      final totals = await stats();
      expect(totals['byLocation'], {'ward-a': 2, 'icu': 1});
      expect(totals['byStatus'], {
        'In Treatment': 1,
        'Admitted': 1,
        'Ready for Discharge': 1,
      });
      expect(totals['lastChange'], {'patientId': 'HPT-TEST01', 'version': 4});
    });

    test('a discharge removes the patient from both totals', () async {
      await patientRef().set(_patientDoc(version: 3));

      await repository.changeStatus(
        'HPT-TEST01',
        PatientStatus.discharged,
        expectedVersion: 3,
      );

      final totals = await stats();
      expect(totals['byLocation'], {'ward-a': 1, 'icu': 1});
      expect(totals['byStatus'], {'In Treatment': 1, 'Admitted': 1});
    });

    test('re-admitting a discharged patient counts them again', () async {
      await patientRef().set(_patientDoc(status: 'Discharged', version: 3));

      await repository.changeStatus(
        'HPT-TEST01',
        PatientStatus.admitted,
        expectedVersion: 3,
      );

      final totals = await stats();
      expect(totals['byLocation'], {'ward-a': 3, 'icu': 1});
      expect(totals['byStatus'], {'In Treatment': 2, 'Admitted': 2});
    });

    test('moving a discharged patient changes no count', () async {
      await patientRef().set(_patientDoc(status: 'Discharged', version: 3));

      await repository.transferPatient(
        patientId: 'HPT-TEST01',
        toLocation: 'icu',
        eventId: 'event-1',
        expectedVersion: 3,
      );

      expect(await stats(), {
        'byLocation': {'ward-a': 2, 'icu': 1},
        'byStatus': {'In Treatment': 2, 'Admitted': 1},
        'lastChange': {'patientId': 'HPT-TEST01', 'version': 4},
      });
    });

    test('a stale change leaves the totals alone', () async {
      await patientRef().set(_patientDoc(version: 3));
      final totalsBefore = await stats();

      await expectLater(
        repository.changeStatus(
          'HPT-TEST01',
          PatientStatus.discharged,
          expectedVersion: 2,
        ),
        throwsA(isA<PatientConflict>()),
      );

      expect(await stats(), totalsBefore);
    });

    test('a retried transfer is not counted twice', () async {
      await patientRef().set(_patientDoc(version: 3));
      Future<void> transfer() => repository.transferPatient(
        patientId: 'HPT-TEST01',
        toLocation: 'icu',
        eventId: 'event-1',
        expectedVersion: 3,
      );

      await transfer();
      await transfer();

      expect((await stats())['byLocation'], {'ward-a': 1, 'icu': 2});
    });
  });

  group('watchHospitalTotals (#92)', () {
    test('reads the counts per department and per status', () async {
      await db.doc('stats/hospital').set({
        'byLocation': {'ward-a': 2, 'icu': 0},
        'byStatus': {'Admitted': 1, 'Ready for Discharge': 1},
        'lastChange': {'patientId': 'seed', 'version': 0},
      });

      final totals = await repository.watchHospitalTotals().first;

      expect(totals.byLocation, {'ward-a': 2, 'icu': 0});
      expect(totals.byStatus, {
        PatientStatus.admitted: 1,
        PatientStatus.readyForDischarge: 1,
      });
      expect(totals.total, 2);
    });

    test('updates by itself after a transfer', () async {
      await db.doc('stats/hospital').set({
        'byLocation': {'ward-a': 1},
        'byStatus': {'In Treatment': 1},
      });
      await patientRef().set(_patientDoc(version: 1));
      await db.doc('users/nurse-uid-1').set({'displayName': 'Test Nurse'});
      final seen = <Map<String, int>>[];
      final subscription = repository.watchHospitalTotals().listen(
        (totals) => seen.add(totals.byLocation),
      );
      await pumpEventQueue();

      await repository.transferPatient(
        patientId: 'HPT-TEST01',
        toLocation: 'icu',
        eventId: 'event-1',
        expectedVersion: 1,
      );
      await pumpEventQueue();
      await subscription.cancel();

      expect(seen.last, {'ward-a': 0, 'icu': 1});
    });

    test('fails if the seed never wrote the totals', () async {
      await db.doc('stats/hospital').delete();

      await expectLater(
        repository.watchHospitalTotals().first,
        throwsStateError,
      );
    });

    for (final (what, field, value) in [
      ('a count that is not a whole number', 'byLocation', {'er': 'two'}),
      ('an unknown status', 'byStatus', {'Asleep': 1}),
      ('a missing map', 'byStatus', null),
    ]) {
      test('fails for $what instead of guessing', () async {
        await db.doc('stats/hospital').set({
          'byLocation': <String, int>{},
          'byStatus': <String, int>{},
          field: value,
        });

        await expectLater(
          repository.watchHospitalTotals().first,
          throwsFormatException,
        );
      });
    }
  });

  test('patientProvider passes on Firestore changes as they happen', () async {
    // The details screen watches this provider, so this is the path a change
    // made on another device takes to the screen (#16).
    await patientRef().set(_patientDoc());
    final container = ProviderContainer(
      overrides: [patientRepositoryProvider.overrideWithValue(repository)],
    );
    addTearDown(container.dispose);
    final statuses = <PatientStatus?>[];
    container.listen(
      patientProvider('HPT-TEST01'),
      (_, next) => statuses.add(next.value?.status),
      fireImmediately: true,
    );

    await pumpEventQueue();
    await repository.changeStatus(
      'HPT-TEST01',
      PatientStatus.discharged,
      expectedVersion: 1,
    );
    await pumpEventQueue();

    expect(statuses.nonNulls, [
      PatientStatus.inTreatment,
      PatientStatus.discharged,
    ]);
  });
}
