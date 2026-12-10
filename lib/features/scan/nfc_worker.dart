import 'dart:async';

import 'package:flutter_nfc_kit/flutter_nfc_kit.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ndef/ndef.dart' as ndef;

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

    String? patientId;

    try {
      final tag = await FlutterNfcKit.poll();
      if (tag.ndefAvailable ?? false) {
        for (var record in await FlutterNfcKit.readNDEFRecords(cached: false)) {
          if (record is ndef.TextRecord && (record.text?.isNotEmpty ?? false)) {
            debugPrint('NFC Text Record: ${record.text}');
            patientId = record.text;
            break;
          } else if (record is ndef.UriRecord &&
              (record.content?.isNotEmpty ?? false)) {
            debugPrint('NFC URI Record: ${record.content}');
            patientId = record.content;
            break;
          } else {
            debugPrint('Unsupported NFC record type: ${record.runtimeType}');
          }
        }
      }
    } catch (e) {
      debugPrint('NFC scan failed or cancelled: $e');
    } finally {
      if (isDialogOpen && rootNavigator.mounted) {
        rootNavigator.pop();
      }
      try {
        await FlutterNfcKit.finish();
      } catch (_) {}
    }

    if (!context.mounted) return;

    if (patientId != null) {
      unawaited(context.push('/patients/$patientId'));
    } else {
      debugPrint('No valid patient ID found in NFC tag.');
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
