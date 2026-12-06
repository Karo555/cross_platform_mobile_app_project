import 'dart:async';

import 'package:material_ui/material_ui.dart';

enum _PatientAction { qr, nfc, id, add }

/// Opens a bottom sheet with options to scan a QR code, scan an NFC tag,
/// or enter a patient ID manually, then navigates to the matching patient.
Future<void> showPatientActionSheet(BuildContext context) async {
  final action = await showModalBottomSheet<_PatientAction>(
    context: context,
    showDragHandle: true,
    builder: (sheetContext) => const _PatientActionSheet(),
  );
  if (action == null || !context.mounted) return;

  switch (action) {
    case _PatientAction.qr:
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(content: Text('QR scanning is not available yet.')),
        );
    case _PatientAction.nfc:
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(content: Text('NFC scanning is not available yet.')),
        );
    case _PatientAction.id:
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(content: Text('Manual search is not available yet.')),
        );
    case _PatientAction.add:
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(content: Text('Adding new patients is not available yet.')),
        );
  }
}

class _PatientActionSheet extends StatelessWidget {
  const _PatientActionSheet();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SafeArea(
      child: Padding(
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
              onTap: () => Navigator.of(context).pop(_PatientAction.qr),
            ),
            ListTile(
              leading: const Icon(Icons.nfc),
              title: const Text('Scan NFC tag'),
              subtitle: const Text('Hold device near an NFC wristband'),
              onTap: () => Navigator.of(context).pop(_PatientAction.nfc),
            ),
            ListTile(
              leading: const Icon(Icons.badge_outlined),
              title: const Text('Enter patient ID'),
              subtitle: const Text('Look up a patient by ID'),
              onTap: () => Navigator.of(context).pop(_PatientAction.id),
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
