import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:patient_tracker/app.dart';
import 'package:patient_tracker/core/widgets/state_views.dart';
import 'package:patient_tracker/data/models/app_user.dart';
import 'package:patient_tracker/data/models/hospital_totals.dart';
import 'package:patient_tracker/data/models/patient.dart';
import 'package:patient_tracker/data/repositories/auth_repository.dart';
import 'package:patient_tracker/data/repositories/patient_repository.dart';
import 'package:patient_tracker/features/auth/screens/login_screen.dart';
import 'package:patient_tracker/features/patients/screens/dashboard_screen.dart';
import 'package:patient_tracker/features/patients/widgets/count_tile.dart';

import '../../support/fake_auth_repository.dart';
import '../../support/fake_patient_repository.dart';

const _receptionist = AppUser(
  uid: 'reception-1',
  email: 'reception@example.com',
  role: UserRole.receptionist,
);

/// What Firestore gives a receptionist (#92): the totals, but no patient
/// records. If the dashboard read patients, it would show an error.
class _TotalsOnlyRepository extends FakePatientRepository {
  _TotalsOnlyRepository(this.totals);

  final HospitalTotals totals;

  @override
  Stream<List<Patient>> watchPatients() =>
      Stream.error(Exception('permission-denied'));

  @override
  Stream<HospitalTotals> watchHospitalTotals() => Stream.value(totals);
}

/// Starts the whole app as a receptionist, without opening anything: the
/// router has to bring them to the dashboard by itself.
Future<void> _startAsReceptionist(
  WidgetTester tester,
  FakePatientRepository patients,
) async {
  tester.view
    ..devicePixelRatio = 1
    ..physicalSize = const Size(400, 1200);
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        authRepositoryProvider.overrideWithValue(
          FakeAuthRepository(user: _receptionist),
        ),
        patientRepositoryProvider.overrideWithValue(patients),
      ],
      child: const PatientTrackerApp(),
    ),
  );
  await tester.pumpAndSettle();
}

const _doctor = AppUser(
  uid: 'doctor-1',
  email: 'doctor@example.com',
  role: UserRole.doctor,
);

/// Starts the whole app and opens the dashboard from the patient list, so the
/// button and the route are tested too.
Future<void> _openDashboard(
  WidgetTester tester,
  FakePatientRepository patients, {
  AppUser user = nurse,
  bool settle = true,
}) async {
  // Tall enough to build every row, because a list only builds what fits.
  tester.view
    ..devicePixelRatio = 1
    ..physicalSize = const Size(400, 1200);
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        authRepositoryProvider.overrideWithValue(
          FakeAuthRepository(user: user),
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
  await tester.tap(find.byTooltip('Dashboard'));
  await wait();
  expect(find.byType(DashboardScreen), findsOneWidget);
}

/// The number on the headline card called [label].
void _expectCard(String label, int value) => expect(
  find.descendant(
    of: find.widgetWithText(Card, label),
    matching: find.text('$value'),
  ),
  findsOneWidget,
  reason: 'the card "$label" should show $value',
);

/// The rows under both headings, as name to count.
Map<String, int> _rows(WidgetTester tester) => {
  for (final tile in tester.widgetList<CountTile>(find.byType(CountTile)))
    tile.label: tile.patients,
};

void main() {
  FakePatientRepository hospital() => FakePatientRepository(
    patients: [
      testPatient(status: PatientStatus.admitted),
      testPatient(patientId: 'HPT-TEST02'),
      testPatient(patientId: 'HPT-TEST03', location: 'radiology'),
      testPatient(
        patientId: 'HPT-TEST04',
        location: 'radiology',
        status: PatientStatus.readyForDischarge,
      ),
      testPatient(patientId: 'HPT-TEST05', status: PatientStatus.discharged),
    ],
  );

  for (final user in [nurse, _doctor]) {
    testWidgets('a ${user.role!.name} sees every metric, without discharged '
        'patients', (tester) async {
      await _openDashboard(tester, hospital(), user: user);

      _expectCard('Patients in the hospital', 4);
      _expectCard('Ready for Discharge', 1);
      expect(_rows(tester), {
        'Admitted': 1,
        'In Treatment': 2,
        'Ready for Discharge': 1,
        'Emergency': 0,
        'Ward A': 2,
        'Radiology': 2,
      });
      expect(find.text('Discharged patients are not counted.'), findsOne);
    });
  }

  testWidgets('updates by itself after a transfer and a discharge', (
    tester,
  ) async {
    final repository = hospital();
    await _openDashboard(tester, repository);

    await repository.transferPatient(
      patientId: 'HPT-TEST04',
      toLocation: 'er',
      eventId: 'event-1',
      expectedVersion: 1,
    );
    await tester.pumpAndSettle();
    _expectCard('Patients in the hospital', 4);
    expect(_rows(tester)['Radiology'], 1);
    expect(_rows(tester)['Emergency'], 1);

    await repository.changeStatus(
      'HPT-TEST04',
      PatientStatus.discharged,
      expectedVersion: 2,
    );
    await tester.pumpAndSettle();
    _expectCard('Patients in the hospital', 3);
    _expectCard('Ready for Discharge', 0);
    expect(_rows(tester)['Emergency'], 0);
  });

  testWidgets('shows a loading state until the data arrives', (tester) async {
    final repository = hospital()..gate = Completer<void>();
    await _openDashboard(tester, repository, settle: false);

    expect(find.text('Loading dashboard...'), findsOneWidget);

    repository.gate!.complete();
    await tester.pumpAndSettle();
    _expectCard('Patients in the hospital', 4);
  });

  testWidgets('shows an empty state when everyone is discharged', (
    tester,
  ) async {
    await _openDashboard(
      tester,
      FakePatientRepository(
        patients: [testPatient(status: PatientStatus.discharged)],
      ),
    );

    expect(find.byType(EmptyState), findsOneWidget);
    expect(find.text('No patients in the hospital'), findsOneWidget);
  });

  testWidgets('shows an error with a retry that reloads the numbers', (
    tester,
  ) async {
    final repository = hospital()..failOnListen = true;
    await _openDashboard(tester, repository);

    expect(find.text('Could not load the dashboard.'), findsOneWidget);

    repository.failOnListen = false;
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();

    expect(find.byType(ErrorState), findsNothing);
    _expectCard('Patients in the hospital', 4);
  });

  testWidgets('a card is read out as one item', (tester) async {
    final handle = tester.ensureSemantics();
    await _openDashboard(tester, hospital());

    expect(
      tester
          .getSemantics(find.text('Patients in the hospital'))
          .getSemanticsData()
          .label,
      'Patients in the hospital\n4',
    );
    handle.dispose();
  });

  group('receptionist (#92)', () {
    // Same numbers as hospital(), but only as totals.
    const totals = HospitalTotals(
      byLocation: {'ward-a': 2, 'radiology': 2},
      byStatus: {
        PatientStatus.admitted: 1,
        PatientStatus.inTreatment: 2,
        PatientStatus.readyForDischarge: 1,
      },
    );

    testWidgets('lands on the dashboard and sees the totals, without reading '
        'any patient record', (tester) async {
      await _startAsReceptionist(tester, _TotalsOnlyRepository(totals));

      expect(find.byType(DashboardScreen), findsOneWidget);
      expect(find.byType(ErrorState), findsNothing);
      _expectCard('Patients in the hospital', 4);
      _expectCard('Ready for Discharge', 1);
      expect(_rows(tester), {
        'Admitted': 1,
        'In Treatment': 2,
        'Ready for Discharge': 1,
        'Emergency': 0,
        'Ward A': 2,
        'Radiology': 2,
      });
    });

    testWidgets('cannot open the patient list or a patient', (tester) async {
      await _startAsReceptionist(tester, _TotalsOnlyRepository(totals));
      final router = GoRouter.of(tester.element(find.byType(DashboardScreen)));

      for (final route in ['/', '/departments', '/patients/HPT-TEST01']) {
        router.go(route);
        await tester.pumpAndSettle();
        expect(find.byType(DashboardScreen), findsOneWidget, reason: route);
      }
    });

    testWidgets('can sign out from the dashboard', (tester) async {
      await _startAsReceptionist(tester, _TotalsOnlyRepository(totals));

      await tester.tap(find.byTooltip('Sign out'));
      await tester.pumpAndSettle();

      expect(find.byType(LoginScreen), findsOneWidget);
    });

    testWidgets('nurses and doctors sign out on the patient list instead', (
      tester,
    ) async {
      await _openDashboard(tester, hospital());

      expect(find.byTooltip('Sign out'), findsNothing);
    });
  });
}
