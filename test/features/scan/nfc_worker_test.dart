import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_nfc_kit/flutter_nfc_kit.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ndef/ndef.dart' as ndef;
import 'package:patient_tracker/features/scan/nfc_worker.dart';

const _nfcChannel = MethodChannel('flutter_nfc_kit/method');

String _tagJson({bool ndefAvailable = true}) => jsonEncode({
  'type': 'iso7816',
  'standard': 'ISO 14443-4 (Type A)',
  'id': '04AABBCC',
  'ndefAvailable': ndefAvailable,
});

String _recordsJson(List<ndef.NDEFRecord> records) =>
    jsonEncode(records.map((r) => r.toRaw().toJson()).toList());

Widget _buildTestApp({
  required TargetPlatform platform,
  required Future<void> Function(BuildContext) onScan,
}) {
  final router = GoRouter(
    initialLocation: '/',
    routes: [
      GoRoute(
        path: '/',
        builder: (context, _) => Scaffold(
          body: Center(
            child: ElevatedButton(
              onPressed: () => unawaited(onScan(context)),
              child: const Text('Start NFC'),
            ),
          ),
        ),
      ),
      GoRoute(
        path: '/patients/:id',
        builder: (_, state) => Scaffold(
          body: Text('Patient ${state.pathParameters['id']}'),
        ),
      ),
    ],
  );

  return MaterialApp.router(
    theme: ThemeData(platform: platform),
    routerConfig: router,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final finishCalls = <MethodCall>[];

  tearDown(() {
    finishCalls.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_nfcChannel, null);
  });

  testWidgets(
    'Android shows dialog during scan, dismisses it on TextRecord, and navigates',
    (tester) async {
      final pollCompleter = Completer<String>();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(_nfcChannel, (call) async {
            switch (call.method) {
              case 'poll':
                return pollCompleter.future;
              case 'readNDEF':
                return _recordsJson([
                  ndef.TextRecord(language: 'en', text: 'HPT-TEST01'),
                ]);
              case 'finish':
                finishCalls.add(call);
                return null;
              default:
                return null;
            }
          });

      await tester.pumpWidget(
        _buildTestApp(
          platform: TargetPlatform.android,
          onScan: (ctx) => const NfcWorker().scanNfc(ctx),
        ),
      );

      await tester.tap(find.text('Start NFC'));
      await tester.pump();

      expect(find.text('Hold device near an NFC wristband'), findsOneWidget);
      expect(find.byType(NfcWorker), findsOneWidget);

      pollCompleter.complete(_tagJson());
      await tester.pumpAndSettle();

      expect(find.byType(NfcWorker), findsNothing);
      expect(find.text('Patient HPT-TEST01'), findsOneWidget);
      expect(finishCalls, isNotEmpty);
    },
  );

  testWidgets(
    'iOS skips custom dialog, reads UriRecord, and navigates to patient',
    (tester) async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(_nfcChannel, (call) async {
            switch (call.method) {
              case 'poll':
                return _tagJson();
              case 'readNDEF':
                return _recordsJson([
                  ndef.UriRecord.fromUri(Uri.parse('HPT-TEST02')),
                ]);
              case 'finish':
                finishCalls.add(call);
                return null;
              default:
                return null;
            }
          });

      await tester.pumpWidget(
        _buildTestApp(
          platform: TargetPlatform.iOS,
          onScan: (ctx) => const NfcWorker().scanNfc(ctx),
        ),
      );

      await tester.tap(find.text('Start NFC'));
      await tester.pumpAndSettle();

      expect(find.byType(NfcWorker), findsNothing);
      expect(find.text('Patient HPT-TEST02'), findsOneWidget);
      expect(finishCalls, isNotEmpty);
    },
  );

  testWidgets(
    'tapping Close on Android dialog dismisses it and finishes NFC session',
    (tester) async {
      final pollCompleter = Completer<String>();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(_nfcChannel, (call) async {
            switch (call.method) {
              case 'poll':
                return pollCompleter.future;
              case 'finish':
                finishCalls.add(call);
                if (!pollCompleter.isCompleted) {
                  pollCompleter.completeError(
                    PlatformException(code: '408', message: 'Cancelled'),
                  );
                }
                return null;
              default:
                return null;
            }
          });

      await tester.pumpWidget(
        _buildTestApp(
          platform: TargetPlatform.android,
          onScan: (ctx) => const NfcWorker().scanNfc(ctx),
        ),
      );

      await tester.tap(find.text('Start NFC'));
      await tester.pump();
      expect(find.byType(NfcWorker), findsOneWidget);

      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();

      expect(find.byType(NfcWorker), findsNothing);
      expect(finishCalls, isNotEmpty);
      expect(find.text('No Patient Found'), findsOneWidget);

      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      expect(find.text('No Patient Found'), findsNothing);
    },
  );

  testWidgets(
    'shows No Patient Found dialog when tag has no NDEF data',
    (tester) async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(_nfcChannel, (call) async {
            switch (call.method) {
              case 'poll':
                return _tagJson(ndefAvailable: false);
              case 'finish':
                finishCalls.add(call);
                return null;
              default:
                return null;
            }
          });

      await tester.pumpWidget(
        _buildTestApp(
          platform: TargetPlatform.android,
          onScan: (ctx) => const NfcWorker().scanNfc(ctx),
        ),
      );

      await tester.tap(find.text('Start NFC'));
      await tester.pumpAndSettle();

      expect(find.byType(NfcWorker), findsNothing);
      expect(find.text('No Patient Found'), findsOneWidget);
      expect(
        find.text('No valid patient ID found in the NFC tag.'),
        findsOneWidget,
      );
      expect(finishCalls, isNotEmpty);
    },
  );
}
