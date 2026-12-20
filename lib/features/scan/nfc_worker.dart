import 'dart:async';

import 'package:flutter_nfc_kit/flutter_nfc_kit.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ndef/ndef.dart' as ndef;

import 'pid_validator.dart';

class NfcWorker extends StatelessWidget {
  const NfcWorker({super.key});

  @override
  Widget build(BuildContext context) {
    return Dialog(
      child: Padding(
        padding: const .all(8.0),
        child: Column(
          mainAxisSize: .min,
          mainAxisAlignment: .center,
          children: <Widget>[
            const SizedBox(height: 15),
            const Icon(Icons.nfc, size: 48,),
            const SizedBox(height: 15),
            const Text('Hold device near an NFC wristband'),
            const SizedBox(height: 15),
            TextButton(
              onPressed: () {
                Navigator.pop(context);
              },
              child: const Text('Close'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> scanNfc(BuildContext context) async {
    final isAndroid = Theme.of(context).platform == TargetPlatform.android;
    final rootNavigator = Navigator.of(context, rootNavigator: true);
    var isDialogOpen = false;

    if (isAndroid) {
      isDialogOpen = true;
      unawaited(
        showDialog<void>(
          context: context,
          builder: (BuildContext ctx) {
            return const NfcWorker();
          },
        ).whenComplete(() {
          isDialogOpen = false;
          unawaited(FlutterNfcKit.finish().catchError((_) {}));
        }),
      );
    }

    String? patientID;

    try {
      final tag = await FlutterNfcKit.poll();
      if (tag.ndefAvailable ?? false) {
        for (var record in await FlutterNfcKit.readNDEFRecords(cached: false)) {
          if (record is ndef.TextRecord && (record.text?.isNotEmpty ?? false)) {
            debugPrint('[NFC] Text Record: ${record.text}');
            final pid = parsePID(record.text!);
            if (pid != null) {
              debugPrint('[NFC] Parsed PID: $pid');
              patientID = pid;
              break;
            }
            debugPrint('[NFC] Not a valid patient ID.');
          } else if (record is ndef.UriRecord && (record.content?.isNotEmpty ?? false)) {
            debugPrint('[NFC] URI Record: ${record.content}');
            final pid = parsePID(record.content!);
            if (pid != null) {
              debugPrint('[NFC] Parsed PID: $pid');
              patientID = pid;
              break;
            }
            debugPrint('[NFC] Not a valid patient ID.');
          } else {
            debugPrint('[NFC] Unsupported record type: ${record.runtimeType}');
          }
        }
      }
    } catch (e) {
      debugPrint('[NFC] Scan failed or cancelled: $e');
    } finally {
      if (isDialogOpen && rootNavigator.mounted) {
        rootNavigator.pop();
      }
      try {
        await FlutterNfcKit.finish();
      } catch (_) {}
    }

    if (!context.mounted) return;

    if (patientID != null) {
      unawaited(context.push('/patients/$patientID'));
    } else {
      debugPrint('[NFC] No valid patient ID found in NFC tag.');
      await showDialog<void>(
        context: context,
        builder: (context) {
          return AlertDialog(
            title: const Text('No Patient Found'),
            content: const Text('No valid patient ID found in the NFC tag.'),
            actions: [
              TextButton(
                onPressed: () {
                  Navigator.pop(context);
                },
                child: const Text('OK'),
              ),
            ],
          );
        },
      );
    }
  }
}
