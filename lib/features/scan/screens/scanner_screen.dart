import 'package:flutter_zxing/scanner.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:permission_handler/permission_handler.dart';

import '../pid_validator.dart';

/// Scans a patient wristband or chart QR code and opens the matching patient.
class ScannerScreen extends StatefulWidget {
  const ScannerScreen({super.key});

  @override
  State<ScannerScreen> createState() => _ScannerScreenState();
}

class _ScannerScreenState extends State<ScannerScreen> {
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: BarcodeScanner(
        onOpenSettings: openAppSettings,
        template: ScannerTemplate(
          hint: 'Align the code within the frame.',
          showResult: false,
          check: (code) async {
            debugPrint('[Scanner] Scanned code: ${code.text}');
            final pid = parsePID(code.text);
            if (pid != null) {
              debugPrint('[Scanner] Parsed PID: $pid');
              context.pushReplacement('/patients/$pid');
              return const ScanVerdict.accept();
            }
            debugPrint('[Scanner] Not a valid patient ID.');
            return const ScanVerdict.reject(title: 'Code does not point to a patient record');
          },
        ),
      ),
    );
  }
}
