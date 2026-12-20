import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:patient_tracker/app.dart';
import 'package:patient_tracker/core/widgets/state_views.dart';
import 'package:patient_tracker/data/models/patient.dart';
import 'package:patient_tracker/data/repositories/auth_repository.dart';
import 'package:patient_tracker/data/repositories/patient_repository.dart';
import 'package:patient_tracker/features/patients/screens/patient_details_screen.dart';
import 'package:patient_tracker/features/patients/widgets/patient_tile.dart';
import 'package:patient_tracker/features/scan/screens/scanner_screen.dart';

import '../../support/fake_auth_repository.dart';
import '../../support/fake_patient_repository.dart';

/// Starts the whole app as a signed-in nurse, so routing is tested too.
Future<void> _pumpApp(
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
  if (settle) await tester.pumpAndSettle();
}

void main() {
  testWidgets('shows name, status, ID and last recorded location', (
    tester,
  ) async {
    await _pumpApp(
      tester,
      FakePatientRepository(
        patients: [
          testPatient(),
          testPatient(
            patientId: 'HPT-TEST02',
            name: 'Test Patient 02',
            location: 'radiology',
            status: PatientStatus.discharged,
          ),
        ],
      ),
    );

    expect(find.byType(PatientTile), findsNWidgets(2));
    expect(find.text('Test Patient 01'), findsOneWidget);
    expect(find.text('HPT-TEST01'), findsOneWidget);
    expect(find.text('In Treatment'), findsOneWidget);
    expect(find.textContaining('Last recorded: Ward A'), findsOneWidget);
    expect(find.text('Discharged'), findsOneWidget);
    expect(find.textContaining('Last recorded: Radiology'), findsOneWidget);
  });

  testWidgets('updates by itself when a patient is transferred', (
    tester,
  ) async {
    final repository = FakePatientRepository(patients: [testPatient()]);
    await _pumpApp(tester, repository);
    expect(find.textContaining('Last recorded: Ward A'), findsOneWidget);

    repository.update([testPatient(location: 'radiology')]);
    await tester.pumpAndSettle();

    expect(find.textContaining('Last recorded: Ward A'), findsNothing);
    expect(find.textContaining('Last recorded: Radiology'), findsOneWidget);
  });

  testWidgets('a list left open past midnight says "Yesterday"', (
    tester,
  ) async {
    await _pumpApp(
      tester,
      FakePatientRepository(
        patients: [testPatient(locationUpdatedAt: clock.now())],
      ),
    );
    expect(find.textContaining('Yesterday'), findsNothing);

    final now = clock.now();
    await tester.pump(
      DateTime(now.year, now.month, now.day + 1).difference(now) +
          const Duration(seconds: 1),
    );

    expect(find.textContaining('Last recorded: Ward A · Yesterday'), findsOne);
  });

  testWidgets('shows the location ID if the location is unknown', (
    tester,
  ) async {
    await _pumpApp(
      tester,
      FakePatientRepository(patients: [testPatient(location: 'icu')]),
    );

    expect(find.textContaining('Last recorded: icu'), findsOneWidget);
  });

  testWidgets('tapping a patient opens their details', (tester) async {
    await _pumpApp(tester, FakePatientRepository(patients: [testPatient()]));

    await tester.tap(find.text('Test Patient 01'));
    await tester.pumpAndSettle();

    expect(find.byType(PatientDetailsScreen), findsOneWidget);
    expect(find.text('HPT-TEST01'), findsOneWidget);

    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();
    expect(find.byType(PatientTile), findsOneWidget);
  });

  testWidgets('shows a loading state until the data arrives', (tester) async {
    final repository = FakePatientRepository(patients: [testPatient()])
      ..gate = Completer<void>();
    await _pumpApp(tester, repository, settle: false);
    await tester.pump();

    expect(find.byType(LoadingState), findsOneWidget);

    repository.gate!.complete();
    await tester.pumpAndSettle();
    expect(find.byType(PatientTile), findsOneWidget);
  });

  testWidgets('shows an empty state without patients', (tester) async {
    await _pumpApp(tester, FakePatientRepository());

    expect(find.byType(EmptyState), findsOneWidget);
    expect(find.text('No patients'), findsOneWidget);
  });

  testWidgets('shows an error with a retry that reloads the list', (
    tester,
  ) async {
    final repository = FakePatientRepository(patients: [testPatient()])
      ..failOnListen = true;
    await _pumpApp(tester, repository);

    expect(find.byType(ErrorState), findsOneWidget);

    repository.failOnListen = false;
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();

    expect(find.byType(ErrorState), findsNothing);
    expect(find.byType(PatientTile), findsOneWidget);
  });

  testWidgets('a row is read out as one item, without the dot', (tester) async {
    final handle = tester.ensureSemantics();
    await _pumpApp(tester, FakePatientRepository(patients: [testPatient()]));

    final label = tester
        .getSemantics(find.byType(PatientTile))
        .getSemanticsData()
        .label;
    expect(label, contains('Test Patient 01'));
    expect(label, contains('In Treatment'));
    expect(label, contains('ID HPT-TEST01'));
    expect(label, contains('Last recorded in Ward A at'));
    expect(label, isNot(contains('·')));
    handle.dispose();
  });

  testWidgets('rows meet tap target and contrast guidelines', (tester) async {
    final handle = tester.ensureSemantics();
    await _pumpApp(
      tester,
      FakePatientRepository(
        patients: [
          for (final status in PatientStatus.values)
            testPatient(
              patientId: 'HPT-${status.name}',
              name: 'Patient ${status.name}',
              status: status,
            ),
        ],
      ),
    );

    await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
    await expectLater(tester, meetsGuideline(iOSTapTargetGuideline));
    await expectLater(tester, meetsGuideline(textContrastGuideline));
    handle.dispose();
  });

  testWidgets('does not overflow on a small screen with large text', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 480);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authRepositoryProvider.overrideWithValue(
            FakeAuthRepository(user: nurse),
          ),
          patientRepositoryProvider.overrideWithValue(
            FakePatientRepository(
              patients: [
                testPatient(
                  name: 'Test Patient With A Very Long Double-Barrelled Name',
                  status: PatientStatus.readyForDischarge,
                ),
              ],
            ),
          ),
        ],
        child: const MediaQuery(
          data: MediaQueryData(
            size: Size(320, 480),
            textScaler: TextScaler.linear(3),
          ),
          child: PatientTrackerApp(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
  });

  testWidgets('tapping action button opens scan/find bottom sheet', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await _pumpApp(tester, FakePatientRepository(patients: [testPatient()]));

    await tester.tap(find.byType(FloatingActionButton));
    await tester.pumpAndSettle();

    expect(find.text('Find or scan patient'), findsOneWidget);
    expect(find.text('Scan QR code'), findsOneWidget);
    expect(find.text('Scan NFC tag'), findsOneWidget);
    expect(find.text('Enter patient ID'), findsNothing);
    expect(find.text('Add a new patient'), findsOneWidget);
    expect(find.text('Fill admission form'), findsOneWidget);
  });

  testWidgets('tapping "Scan QR code" opens the scanner', (tester) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await _pumpApp(tester, FakePatientRepository(patients: [testPatient()]));

    await tester.tap(find.byType(FloatingActionButton));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Scan QR code'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.byType(ScannerScreen), findsOneWidget);
  });

  testWidgets('top bar search filters patients interactively by ID', (
    tester,
  ) async {
    await _pumpApp(
      tester,
      FakePatientRepository(
        patients: [
          testPatient(patientId: 'HPT-TEST01', name: 'Test Patient 01'),
          testPatient(patientId: 'HPT-TEST02', name: 'Test Patient 02'),
        ],
      ),
    );

    expect(find.byType(TextField), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'TEST02');
    await tester.pumpAndSettle();

    expect(find.text('Test Patient 01'), findsNothing);
    expect(find.text('Test Patient 02'), findsOneWidget);

    await tester.tap(find.text('Test Patient 02'));
    await tester.pumpAndSettle();

    expect(find.byType(PatientDetailsScreen), findsOneWidget);
    expect(find.text('HPT-TEST02'), findsOneWidget);
  });

  testWidgets('closing top bar search restores the full list', (tester) async {
    await _pumpApp(
      tester,
      FakePatientRepository(
        patients: [
          testPatient(patientId: 'HPT-TEST01', name: 'Test Patient 01'),
          testPatient(patientId: 'HPT-TEST02', name: 'Test Patient 02'),
        ],
      ),
    );

    await tester.enterText(find.byType(TextField), 'TEST02');
    await tester.pumpAndSettle();
    expect(find.text('Test Patient 01'), findsNothing);

    await tester.tap(find.byTooltip('Close search'));
    await tester.pumpAndSettle();

    expect(find.text('Test Patient 01'), findsOneWidget);
    expect(find.text('Test Patient 02'), findsOneWidget);
    expect(find.byTooltip('Sign out'), findsOneWidget);
  });

  testWidgets('top bar has sign out on left, replaced by back during search, and keeps filter button', (
    tester,
  ) async {
    await _pumpApp(tester, FakePatientRepository(patients: [testPatient()]));

    final appBar = find.byType(AppBar);
    final signOutButton = find.byTooltip('Sign out');
    final searchField = find.byType(TextField);
    final filterButton = find.byTooltip('Filter patients');

    expect(signOutButton, findsOneWidget);
    expect(searchField, findsOneWidget);
    expect(filterButton, findsOneWidget);
    expect(
      tester.getCenter(signOutButton).dx,
      lessThan(tester.getCenter(searchField).dx),
    );
    expect(
      tester.getCenter(filterButton).dx,
      greaterThan(tester.getCenter(searchField).dx),
    );
    expect(find.descendant(of: appBar, matching: signOutButton), findsOneWidget);

    await tester.tap(searchField);
    await tester.pumpAndSettle();

    expect(signOutButton, findsNothing);
    expect(find.byTooltip('Close search'), findsOneWidget);
    expect(filterButton, findsOneWidget);
  });

  testWidgets('status and location filter drawer narrows the patient list', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await _pumpApp(
      tester,
      FakePatientRepository(
        patients: [
          testPatient(
            patientId: 'HPT-TEST01',
            name: 'Test Patient 01',
            location: 'ward-a',
            status: PatientStatus.inTreatment,
          ),
          testPatient(
            patientId: 'HPT-TEST02',
            name: 'Test Patient 02',
            location: 'radiology',
            status: PatientStatus.discharged,
          ),
          testPatient(
            patientId: 'HPT-TEST03',
            name: 'Test Patient 03',
            location: 'ward-a',
            status: PatientStatus.discharged,
          ),
        ],
      ),
    );

    // Open filter bottom drawer
    await tester.tap(find.byTooltip('Filter patients'));
    await tester.pumpAndSettle();

    expect(find.text('Filters'), findsOneWidget);
    expect(find.text('Status'), findsOneWidget);
    expect(find.text('Location'), findsOneWidget);
    expect(find.text('All'), findsNothing);

    // Multi-select Status -> Discharged and In Treatment
    await tester.tap(find.widgetWithText(FilterChip, 'Discharged'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilterChip, 'In Treatment'));
    await tester.pumpAndSettle();

    // Filter by Location -> Ward A
    await tester.tap(find.widgetWithText(FilterChip, 'Ward A'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();

    expect(find.text('Test Patient 01'), findsOneWidget);
    expect(find.text('Test Patient 02'), findsNothing);
    expect(find.text('Test Patient 03'), findsOneWidget);

    // Reopen drawer while searching and clear filters
    await tester.tap(find.byType(TextField));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Filter patients'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Clear'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();

    expect(find.text('Test Patient 01'), findsOneWidget);
    expect(find.text('Test Patient 02'), findsOneWidget);
    expect(find.text('Test Patient 03'), findsOneWidget);
  });

  testWidgets('Scan NFC tag tile is disabled when NFC is not supported', (
    tester,
  ) async {
    const nfcChannel = MethodChannel('flutter_nfc_kit/method');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(nfcChannel, (call) async {
          if (call.method == 'getNFCAvailability') {
            return 'not_supported';
          }
          return null;
        });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(nfcChannel, null);
    });

    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await _pumpApp(tester, FakePatientRepository(patients: [testPatient()]));

    await tester.tap(find.byType(FloatingActionButton));
    await tester.pumpAndSettle();

    expect(find.text('Your device does not support NFC.'), findsOneWidget);

    await tester.tap(find.text('Scan NFC tag'));
    await tester.pumpAndSettle();

    // Tile is disabled, so the bottom sheet stays open.
    expect(find.text('Find or scan patient'), findsOneWidget);
  });
}
