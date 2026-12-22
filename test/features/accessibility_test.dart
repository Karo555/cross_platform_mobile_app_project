import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:patient_tracker/app.dart';
import 'package:patient_tracker/core/connectivity.dart';
import 'package:patient_tracker/core/widgets/inline_notice.dart';
import 'package:patient_tracker/core/widgets/state_views.dart';
import 'package:patient_tracker/data/models/app_user.dart';
import 'package:patient_tracker/data/models/patient.dart';
import 'package:patient_tracker/data/repositories/auth_repository.dart';
import 'package:patient_tracker/data/repositories/patient_repository.dart';
import 'package:patient_tracker/features/auth/screens/login_screen.dart';
import 'package:patient_tracker/features/auth/screens/no_access_screen.dart';
import 'package:patient_tracker/features/patients/screens/dashboard_screen.dart';
import 'package:patient_tracker/features/patients/screens/departments_screen.dart';
import 'package:patient_tracker/features/patients/screens/history_screen.dart';
import 'package:patient_tracker/features/patients/screens/patient_details_screen.dart';
import 'package:patient_tracker/features/patients/screens/patient_list_screen.dart';
import 'package:patient_tracker/features/patients/screens/transfer_screen.dart';
import 'package:patient_tracker/features/patients/widgets/change_status_dialog.dart';
import 'package:patient_tracker/features/patients/widgets/transfer_dialog.dart';

import '../support/fake_auth_repository.dart';
import '../support/fake_patient_repository.dart';

/// Accessibility and small-screen layout, checked on every screen (#39).
///
/// These are criteria the report has to claim, so they are asserted here
/// rather than eyeballed on a device. A device check only covers the one
/// screen size, font size and colour mode that device happens to be set to,
/// and it cannot be repeated in CI.
///
/// The guidelines are Flutter's own:
///
/// - [androidTapTargetGuideline] — 48x48, Material's minimum
/// - [iOSTapTargetGuideline] — 44x44, the Human Interface Guidelines minimum
/// - [labeledTapTargetGuideline] — every control carries a screen-reader label
/// - [textContrastGuideline] — WCAG AA contrast for the text on screen
///
/// The sweep runs in light and dark mode, because a seeded colour scheme can
/// meet contrast in one and miss it in the other.
///
/// Contrast is only checked for text the guideline can find on screen where
/// it sits, so each screen is checked twice: as it arrives, and scrolled to
/// its end. Text in between, in the middle of a long list, is not checked.
///
/// Every screen and state in [_screens] is checked by both groups below. Not
/// covered are the two states that hold a spinner — a screen still loading,
/// and a dialog mid-write — because `pumpAndSettle` cannot settle a
/// continuous animation; both are a labelled [CircularProgressIndicator] over
/// the layout that is checked here.
///
/// What this cannot cover is the real hardware: gloved taps, sunlight and
/// the actual rendering on the devices in `docs/devices.md`. Those are #37,
/// and its findings get fixed in the screen's own test.

const _doctor = AppUser(
  uid: 'doctor-1',
  email: 'doctor@example.com',
  role: UserRole.doctor,
);

/// Signed in, but with no role: the app lets this account no further than the
/// no-access screen.
const _noRole = AppUser(
  uid: 'stranger-1',
  email: 'stranger@example.com',
  role: null,
);

/// The smallest screen the project targets: an iPhone SE / iPhone 8 at
/// 320x568 logical pixels. What fits here fits on every device in
/// `docs/devices.md`.
const _smallScreen = Size(320, 568);

/// Names, conditions and staff names at the length real hospital data
/// reaches, so layouts are measured at their worst rather than with neat
/// sample data.
Patient _patientWithLongText() {
  final now = DateTime.now();
  return Patient(
    patientId: 'HPT-TEST01',
    name: 'Wilhelmina Fitzgerald-Montgomery',
    age: 87,
    condition: 'Post-operative observation following hip replacement',
    admissionDate: now.subtract(const Duration(days: 9)),
    currentLocation: 'ward-a',
    status: PatientStatus.readyForDischarge,
    lastUpdated: now,
    locationUpdatedAt: now,
    version: 1,
  );
}

FakePatientRepository _repositoryWithHistory() {
  final patients = FakePatientRepository(patients: [_patientWithLongText()]);
  patients.history['HPT-TEST01'] = [
    testHistoryEntry(byName: 'Dr Bartholomew Oyelaran-Whitfield'),
  ];
  return patients;
}

/// Starts the whole app, so each screen is checked with the real app bar,
/// offline banner and action bar around it rather than on its own.
Future<void> _pumpApp(
  WidgetTester tester, {
  FakePatientRepository? patients,
  AppUser? user = nurse,
  bool online = true,
}) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        authRepositoryProvider.overrideWithValue(
          FakeAuthRepository(user: user),
        ),
        patientRepositoryProvider.overrideWithValue(
          patients ?? _repositoryWithHistory(),
        ),
        // Overridden even when online: the real provider needs the
        // connectivity plugin, so without this the status stays unknown and
        // the offline banner could never be checked either way.
        isOnlineProvider.overrideWith((ref) => Stream.value(online)),
      ],
      child: const PatientTrackerApp(),
    ),
  );
  await tester.pumpAndSettle();
}

/// Sets the screen size and the system font size for one test, and puts both
/// back afterwards so the next test starts from the defaults.
void _useScreen(
  WidgetTester tester, {
  Size size = _smallScreen,
  double textScale = 1.0,
  Brightness brightness = Brightness.light,
}) {
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = size;
  tester.platformDispatcher
    ..textScaleFactorTestValue = textScale
    ..platformBrightnessTestValue = brightness;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
}

/// Taps [finder], scrolling it into view first.
///
/// On a 320x568 screen most screens scroll, and a plain `tap()` on something
/// below the fold silently hits whatever is painted at that offset instead —
/// the bottom action bar, usually — which would leave the test checking the
/// screen it started on and passing for the wrong reason.
Future<void> _tap(WidgetTester tester, Finder finder) async {
  // At a large font size a control far down a lazy list has not been built
  // yet, and `ensureVisible` needs it to exist before it can scroll to it.
  if (finder.evaluate().isEmpty) {
    await tester.scrollUntilVisible(finder, 200, maxScrolls: 50);
    await tester.pumpAndSettle();
  }
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

/// Opens the first patient in the list.
///
/// Arrival is asserted on the screen's type, not on text: a `ListView` only
/// builds what fits, so at a large font size the text further down the
/// details screen does not exist yet.
Future<void> _openPatient(WidgetTester tester) async {
  await _tap(tester, find.text('Wilhelmina Fitzgerald-Montgomery').first);
  expect(find.byType(PatientDetailsScreen), findsOneWidget);
}

/// Opens the confirm step of a transfer: the patient, then the transfer
/// screen, then a destination.
Future<void> _openTransferDialog(
  WidgetTester tester, {
  FakePatientRepository? patients,
  bool online = true,
}) async {
  await _pumpApp(tester, patients: patients, online: online);
  await _openPatient(tester);
  await _tap(tester, find.text('Transfer patient'));
  expect(find.byType(TransferScreen), findsOneWidget);
  await _tap(tester, find.widgetWithText(ListTile, 'Emergency'));
  expect(find.byType(TransferDialog), findsOneWidget);
}

/// Opens the confirm step of a status change, which only a doctor can reach.
Future<void> _openStatusDialog(
  WidgetTester tester, {
  FakePatientRepository? patients,
  bool online = true,
}) async {
  await _pumpApp(tester, patients: patients, user: _doctor, online: online);
  await _openPatient(tester);
  await _tap(tester, find.text('Change status'));
  expect(find.byType(ChangeStatusDialog), findsOneWidget);
}

/// One screen or state to check: the name it is reported under, and how to
/// get to it.
///
/// Both groups below walk this list, so a screen added here is checked for
/// tap targets, labels and contrast in both colour modes and for overflow at
/// double the font size. [open] starts the app, navigates, and asserts what
/// it arrived at — by widget type rather than by text, because at a large
/// font size the text further down a lazy list does not exist yet.
typedef _Screen = ({String name, Future<void> Function(WidgetTester) open});

final _screens = <_Screen>[
  (
    name: 'login screen',
    open: (tester) async {
      await _pumpApp(tester, user: null);
      expect(find.byType(LoginScreen), findsOneWidget);
    },
  ),
  (
    name: 'no access screen',
    open: (tester) async {
      await _pumpApp(tester, user: _noRole);
      expect(find.byType(NoAccessScreen), findsOneWidget);
    },
  ),
  (
    name: 'patient list',
    open: (tester) async {
      await _pumpApp(tester);
      expect(find.byType(PatientListScreen), findsOneWidget);
    },
  ),
  (
    name: 'patient list while offline',
    open: (tester) async {
      await _pumpApp(tester, online: false);
      expect(find.byType(PatientListScreen), findsOneWidget);
      // The banner is the point of this case, and it sits above every
      // screen, so check it came up: offline that silently renders the
      // online screen would be a case checking nothing.
      expect(find.byIcon(Icons.cloud_off_outlined), findsOneWidget);
    },
  ),
  (
    name: 'patient list with no patients',
    open: (tester) async {
      await _pumpApp(tester, patients: FakePatientRepository());
      expect(find.byType(EmptyState), findsOneWidget);
    },
  ),
  (
    name: 'patient list that failed to load',
    open: (tester) async {
      await _pumpApp(
        tester,
        patients: FakePatientRepository()..failOnListen = true,
      );
      expect(find.byType(ErrorState), findsOneWidget);
    },
  ),
  (
    name: 'dashboard',
    open: (tester) async {
      await _pumpApp(tester);
      await _tap(tester, find.byTooltip('Dashboard'));
      expect(find.byType(DashboardScreen), findsOneWidget);
    },
  ),
  (
    name: 'dashboard while offline',
    open: (tester) async {
      await _pumpApp(tester, online: false);
      await _tap(tester, find.byTooltip('Dashboard'));
      expect(find.byType(DashboardScreen), findsOneWidget);
      expect(find.byIcon(Icons.cloud_off_outlined), findsOneWidget);
    },
  ),
  (
    name: 'departments',
    open: (tester) async {
      await _pumpApp(tester);
      await _tap(tester, find.byTooltip('Departments'));
      expect(find.byType(DepartmentsScreen), findsOneWidget);
    },
  ),
  (
    name: 'patient details as a nurse',
    open: (tester) async {
      await _pumpApp(tester);
      await _openPatient(tester);
    },
  ),
  (
    name: 'patient details as a doctor',
    open: (tester) async {
      await _pumpApp(tester, user: _doctor);
      await _openPatient(tester);
    },
  ),
  (
    name: 'transfer screen',
    open: (tester) async {
      await _pumpApp(tester);
      await _openPatient(tester);
      await _tap(tester, find.text('Transfer patient'));
      expect(find.byType(TransferScreen), findsOneWidget);
    },
  ),
  (
    name: 'movement history',
    open: (tester) async {
      await _pumpApp(tester);
      await _openPatient(tester);
      await _tap(tester, find.text('Movement history'));
      expect(find.byType(HistoryScreen), findsOneWidget);
    },
  ),
  // Both confirm dialogs, in all three shapes each has. The two notices are
  // the reason they are covered three times rather than once: `InlineNotice`
  // is given an arbitrary colour, so a dialog without a notice says nothing
  // about the contrast of the same dialog with one.
  (
    name: 'change status dialog',
    open: (tester) async {
      await _openStatusDialog(tester);
    },
  ),
  (
    name: 'change status dialog while offline',
    open: (tester) async {
      await _openStatusDialog(tester, online: false);
      // `colorScheme.onSurfaceVariant` on the dialog surface.
      expect(find.byType(InlineNotice), findsOneWidget);
    },
  ),
  (
    name: 'change status dialog after a failed change',
    open: (tester) async {
      await _openStatusDialog(
        tester,
        // The conflict message, which is the longest text the dialog can
        // show and the one a doctor most needs to be able to read.
        patients: _repositoryWithHistory()
          ..writeError = const PatientConflict(),
      );
      // A status other than the current one, so that Confirm is enabled.
      await _tap(
        tester,
        find.widgetWithText(RadioListTile<PatientStatus>, 'Admitted'),
      );
      await _tap(tester, find.widgetWithText(FilledButton, 'Confirm'));
      // `colorScheme.error` on the dialog surface.
      expect(find.byType(InlineNotice), findsOneWidget);
    },
  ),
  (
    name: 'transfer confirmation dialog',
    open: (tester) async {
      await _openTransferDialog(tester);
    },
  ),
  (
    name: 'transfer confirmation dialog while offline',
    open: (tester) async {
      await _openTransferDialog(tester, online: false);
      // `colorScheme.onSurfaceVariant` on the dialog surface.
      expect(find.byType(InlineNotice), findsOneWidget);
    },
  ),
  (
    name: 'transfer confirmation dialog after a failed transfer',
    open: (tester) async {
      await _openTransferDialog(
        tester,
        // The conflict message, which is the longest text the dialog can
        // show and the one a nurse most needs to be able to read.
        patients: _repositoryWithHistory()
          ..writeError = const PatientConflict(),
      );
      await _tap(tester, find.widgetWithText(FilledButton, 'Transfer'));
      // `colorScheme.error` on the dialog surface.
      expect(find.byType(InlineNotice), findsOneWidget);
    },
  ),
];

/// Scrolls every scrollable on screen to its end, a screenful at a time, and
/// reports whether anything moved.
///
/// Lists build lazily, so rows below the fold are never laid out or painted
/// until they are scrolled to. Without this, an overflow check would only
/// cover the first screenful — which has the most room and is the least
/// likely to break.
///
/// The position is driven directly rather than by dragging: a drag depends
/// on hit testing, and on a screen with a dialog it lands on the barrier
/// instead of the list, which would silently scroll nothing. Every scrollable
/// is covered rather than the first, because a dialog has its own.
Future<bool> _scrollToEnd(WidgetTester tester) async {
  var scrolled = false;
  final count = find.byType(Scrollable).evaluate().length;
  for (var index = 0; index < count; index++) {
    // Bounded: a list that grew as fast as it was scrolled would otherwise
    // hang the test instead of failing it.
    for (var step = 0; step < 40; step++) {
      final scrollables = tester
          .stateList<ScrollableState>(find.byType(Scrollable))
          .toList();
      if (index >= scrollables.length) break;

      final position = scrollables[index].position;
      if (!position.hasContentDimensions) break;
      if (position.pixels >= position.maxScrollExtent) break;

      // A screenful at a time, so each row is laid out and painted on the
      // way past instead of being skipped over.
      final stride = math.max(position.viewportDimension, 100.0);
      position.jumpTo(
        math.min(position.pixels + stride, position.maxScrollExtent),
      );
      await tester.pumpAndSettle();
      scrolled = true;
    }
  }
  return scrolled;
}

/// Checks the screen that is currently up against all four guidelines.
Future<void> _expectAccessible(WidgetTester tester) async {
  final handle = tester.ensureSemantics();
  try {
    await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
    await expectLater(tester, meetsGuideline(iOSTapTargetGuideline));
    await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
    await expectLater(tester, meetsGuideline(textContrastGuideline));
  } finally {
    // Disposed even when a guideline fails, so that the failure is reported
    // on its own rather than alongside "a SemanticsHandle was active".
    // `addTearDown` cannot do this: the framework checks for live handles at
    // the end of the test body, before any teardown runs.
    handle.dispose();
  }
}

void main() {
  // Both brightnesses: the app ships a dark theme, and a seeded colour scheme
  // can meet contrast in one mode and miss it in the other.
  for (final brightness in Brightness.values) {
    group('tap targets, labels and contrast in ${brightness.name} mode', () {
      for (final screen in _screens) {
        testWidgets(screen.name, (tester) async {
          _useScreen(tester, brightness: brightness);
          await screen.open(tester);
          await _expectAccessible(tester);
          // The guidelines only see what is on screen: they skip a node that
          // is not hit-testable where it sits, and text below the fold on a
          // 320x568 screen is exactly that. So a screen that scrolls is
          // checked a second time at its end — which, on the transfer
          // dialog, is where the notices are.
          if (await _scrollToEnd(tester)) {
            await _expectAccessible(tester);
          }
        });
      }
    });
  }

  // A larger system font size is what actually breaks layouts: every box
  // grows but the screen does not. Text cut off here is text a nurse cannot
  // read on their own phone.
  group('no overflow on a 320x568 screen at double the font size', () {
    for (final screen in _screens) {
      testWidgets(screen.name, (tester) async {
        _useScreen(tester, textScale: 2.0);
        await screen.open(tester);
        await _scrollToEnd(tester);
        expect(tester.takeException(), isNull);
      });
    }
  });

  // The notch and the home indicator are the layout difference between the
  // two platforms that actually bites: the bottom action bar is the app's
  // primary control, and on an iPhone it sits right where the home indicator
  // is. `docs/devices.md` lists the test iPhone, whose insets these are.
  group('iPhone safe area', () {
    const iPhone13Insets = FakeViewPadding(top: 47 * 3, bottom: 34 * 3);

    testWidgets('the action bar clears the home indicator', (tester) async {
      _useScreen(tester, size: const Size(390 * 3, 844 * 3));
      tester.view.devicePixelRatio = 3.0;
      tester.view
        ..padding = iPhone13Insets
        ..viewPadding = iPhone13Insets;

      await _pumpApp(tester);
      await _openPatient(tester);

      final button = find.widgetWithText(FilledButton, 'Transfer patient');
      expect(button, findsOneWidget);

      // The whole button, not just its centre, has to sit above the home
      // indicator: a button overlapping it is one the system gesture eats.
      final bottomInset =
          tester.view.padding.bottom / tester.view.devicePixelRatio;
      final screenHeight =
          tester.view.physicalSize.height / tester.view.devicePixelRatio;
      expect(
        tester.getRect(button).bottom,
        lessThanOrEqualTo(screenHeight - bottomInset),
        reason: 'the action bar runs under the home indicator',
      );

      await _expectAccessible(tester);
    });

    testWidgets('the patient list clears the notch', (tester) async {
      _useScreen(tester, size: const Size(390 * 3, 844 * 3));
      tester.view.devicePixelRatio = 3.0;
      tester.view
        ..padding = iPhone13Insets
        ..viewPadding = iPhone13Insets;

      await _pumpApp(tester);
      expect(find.byType(PatientListScreen), findsOneWidget);

      final topInset = tester.view.padding.top / tester.view.devicePixelRatio;
      expect(
        tester.getRect(find.text('Patients')).top,
        greaterThanOrEqualTo(topInset),
        reason: 'the app bar title runs under the notch',
      );

      await _expectAccessible(tester);
    });
  });
}
