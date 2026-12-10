import 'dart:async';

import 'package:flutter_nfc_kit/flutter_nfc_kit.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../scan/nfc_worker.dart';

enum _PatientAction { scan, nfc, add }

/// Opens a bottom sheet with options to scan a QR code, scan an NFC tag,
/// or add a new patient.
Future<void> showPatientActionSheet(BuildContext context) async {
  final action = await showModalBottomSheet<_PatientAction>(
    context: context,
    showDragHandle: true,
    builder: (sheetContext) => const _PatientActionSheet(),
  );
  if (action == null || !context.mounted) return;

  switch (action) {
    case _PatientAction.scan:
      unawaited(context.push('/scan'));
    case _PatientAction.nfc:
      await const NfcWorker().scanNfc(context);
    case _PatientAction.add:
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(content: Text('Adding new patients is not available yet.')),
        );
  }
}

class _PatientActionSheet extends StatefulWidget {
  const _PatientActionSheet();

  @override
  State<_PatientActionSheet> createState() => _PatientActionSheetState();
}

class _PatientActionSheetState extends State<_PatientActionSheet> {
  var nfcStatus = NFCAvailability.not_supported;
  var nfcStatusMessage = 'Checking NFC availability...';

  @override
  void initState() {
    super.initState();

    // Assume desktop on non-mobile platforms. Web target does not support
    // reading NFC tags, only writing them, so we disable this option.
    if (Theme.of(context).platform != TargetPlatform.android &&
        Theme.of(context).platform != TargetPlatform.iOS) {
      setState(() {
        nfcStatus = NFCAvailability.not_supported;
        nfcStatusMessage = 'Desktop app does not support reading NFC tags.';
      });
      return;
    }

    FlutterNfcKit.nfcAvailability.then((status) {
      setState(() {
        nfcStatus = status;
      });
      if (status == NFCAvailability.not_supported) {
        nfcStatusMessage = 'Your device does not support NFC.';
      } else if (status == NFCAvailability.disabled) {
        nfcStatusMessage = 'NFC is disabled. Enable in settings to scan.';
      } else {
        nfcStatusMessage = 'Hold device near an NFC wristband';
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.only(bottom: 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 4, 24, 8),
              child: Text(
                'Find or scan patient',
                style: theme.textTheme.titleMedium,
              ),
            ),
            ListTile(
              leading: const Icon(Icons.qr_code_scanner),
              title: const Text('Scan QR code'),
              subtitle: const Text('Scan a patient wristband or chart'),
              onTap: () => Navigator.of(context).pop(_PatientAction.scan),
            ),
            ListTile(
              leading: const Icon(Icons.nfc),
              title: const Text('Scan NFC tag'),
              subtitle: Text(nfcStatusMessage),
              enabled: nfcStatus == NFCAvailability.available,
              onTap: () => Navigator.of(context).pop(_PatientAction.nfc),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 4, 24, 8),
              child: Text(
                'Add a new patient',
                style: theme.textTheme.titleMedium,
              ),
            ),
            ListTile(
              leading: const Icon(Icons.person_add),
              title: const Text('Fill admission form'),
              subtitle: const Text('Add a new patient to the system'),
              onTap: () => Navigator.of(context).pop(_PatientAction.add),
            ),
          ],
        ),
      ),
    );
  }
}
