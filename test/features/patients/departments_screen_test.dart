import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:patient_tracker/app.dart';
import 'package:patient_tracker/core/widgets/state_views.dart';
import 'package:patient_tracker/data/models/patient.dart';
import 'package:patient_tracker/data/repositories/auth_repository.dart';
import 'package:patient_tracker/data/repositories/patient_repository.dart';
import 'package:patient_tracker/features/patients/department_counts.dart';
import 'package:patient_tracker/features/patients/screens/departments_screen.dart';

import '../../support/fake_auth_repository.dart';
import '../../support/fake_patient_repository.dart';

/// Starts the whole app and opens the screen from the patient list, so the
/// button and the route are tested too.
Future<void> _openDepartments(
  WidgetTester tester,
  FakePatientRepository patients, {
  bool settle = true,
}) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        authRepositoryProvider.overrideWithValue(
          FakeAuthRepository(user: nurse),
        ),
        patientRepositoryProvider.overrideWithValue(patients),
      ],
      child: const PatientTrackerApp(),
    ),
  );
  // Not `pumpAndSettle` while loading: the spinner never settles.
  Future<void> wait() async {
    if (settle) {
      await tester.pumpAndSettle();
    } else {
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
    }
  }

  await wait();
  await tester.tap(find.byTooltip('Departments'));
  await wait();
  expect(find.byType(DepartmentsScreen), findsOneWidget);
}

/// Checks the count shown in the row of [department].
void _expectCount(String department, int count) {
  expect(
    find.descendant(
      of: find.widgetWithText(ListTile, department),
      matching: find.text('$count'),
    ),
    findsOneWidget,
    reason: '$department should show $count',
  );
}

void main() {
  group('departmentCounts (#92)', () {
    test('names the counts in the order of the locations, with zeros', () {
      final rows = departmentCounts({'radiology': 2, 'er': 1}, testLocations);
      expect(
        [for (final (:location, :patients) in rows) (location.id, patients)],
        [
          for (final location in testLocations)
            (
              location.id,
              switch (location.id) {
                'radiology' => 2,
                'er' => 1,
                _ => 0,
              },
            ),
        ],
      );
    });

    test('adds an unknown location at the end under its ID', () {
      final rows = departmentCounts({'mars': 3}, testLocations);
      expect(rows.last.location.name, 'mars');
      expect(rows.last.patients, 3);
      expect(rows, hasLength(testLocations.length + 1));
    });
  });

  group('countPatientsByDepartment', () {
    Map<String, int> count(List<Patient> patients) => {
      for (final d in countPatientsByDepartment(patients, testLocations))
        d.location.name: d.patients,
    };

    test('includes departments without patients, in the given order', () {
      final counts = count([testPatient(), testPatient()]);

      expect(counts, {'Emergency': 0, 'Ward A': 2, 'Radiology': 0});
      expect(counts.keys, ['Emergency', 'Ward A', 'Radiology']);
    });

    test('leaves out only discharged patients', () {
      final counts = count([
        for (final status in PatientStatus.values) testPatient(status: status),
      ]);

      expect(counts['Ward A'], PatientStatus.values.length - 1);
    });

    test('keeps patients whose location is unknown, under its ID', () {
      expect(count([testPatient(location: 'icu')]), {
        'Emergency': 0,
        'Ward A': 0,
        'Radiology': 0,
        'icu': 1,
      });
    });
  });

  testWidgets('shows the count for every department', (tester) async {
    await _openDepartments(
      tester,
      FakePatientRepository(
        patients: [
          testPatient(),
          testPatient(patientId: 'HPT-TEST02'),
          testPatient(patientId: 'HPT-TEST03', location: 'radiology'),
        ],
      ),
    );

    _expectCount('Emergency', 0);
    _expectCount('Ward A', 2);
    _expectCount('Radiology', 1);
  });

  testWidgets('stays correct after a transfer and a discharge', (tester) async {
    final repository = FakePatientRepository(patients: [testPatient()]);
    await _openDepartments(tester, repository);
    _expectCount('Ward A', 1);

    await repository.transferPatient(
      patientId: 'HPT-TEST01',
      toLocation: 'radiology',
      eventId: 'event-1',
      expectedVersion: 1,
    );
    await tester.pumpAndSettle();
    _expectCount('Ward A', 0);
    _expectCount('Radiology', 1);

    await repository.changeStatus(
      'HPT-TEST01',
      PatientStatus.discharged,
      expectedVersion: 2,
    );
    await tester.pumpAndSettle();
    _expectCount('Radiology', 0);
  });

  testWidgets('shows zeros when there are no patients', (tester) async {
    await _openDepartments(tester, FakePatientRepository());

    _expectCount('Emergency', 0);
    _expectCount('Ward A', 0);
    _expectCount('Radiology', 0);
  });

  testWidgets('shows a loading state until the data arrives', (tester) async {
    final repository = FakePatientRepository(patients: [testPatient()])
      ..gate = Completer<void>();
    await _openDepartments(tester, repository, settle: false);

    expect(find.text('Loading departments...'), findsOneWidget);

    repository.gate!.complete();
    await tester.pumpAndSettle();
    _expectCount('Ward A', 1);
  });

  testWidgets('shows an empty state without departments', (tester) async {
    await _openDepartments(tester, FakePatientRepository(locations: const []));

    expect(find.byType(EmptyState), findsOneWidget);
    expect(find.text('No departments'), findsOneWidget);
  });

  testWidgets('shows an error with a retry that reloads the counts', (
    tester,
  ) async {
    final repository = FakePatientRepository(patients: [testPatient()])
      ..failOnListen = true;
    await _openDepartments(tester, repository);

    expect(find.text('Could not load the departments.'), findsOneWidget);

    repository.failOnListen = false;
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();

    expect(find.byType(ErrorState), findsNothing);
    _expectCount('Ward A', 1);
  });

  testWidgets('a row is read out as one item with its count', (tester) async {
    final handle = tester.ensureSemantics();
    await _openDepartments(
      tester,
      FakePatientRepository(patients: [testPatient()]),
    );

    String label(String department) => tester
        .getSemantics(find.widgetWithText(ListTile, department))
        .getSemanticsData()
        .label;
    expect(label('Ward A'), 'Ward A\n1 patient');
    expect(label('Emergency'), 'Emergency\n0 patients');
    handle.dispose();
  });
}
