import 'package:flutter_zxing/scanner.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

/// Scans a patient wristband or chart QR code and opens the matching patient.
class ScannerScreen extends StatefulWidget {
  const ScannerScreen({super.key});

  @override
  State<ScannerScreen> createState() => _ScannerScreenState();
}

class _ScannerScreenState extends State<ScannerScreen> {
  var _handled = false;

  void _onDetect(BarcodeCapture capture) {
    if (_handled || !mounted) return;
    final patientId = capture.barcode.text.trim();
    if (patientId.isEmpty) return;

    _handled = true;
    context.pushReplacement('/patients/${Uri.encodeComponent(patientId)}');
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: BarcodeScanner(
        onDetect: _onDetect,
        template: const ScannerTemplate(
          formats: {BarcodeFormat.qrCode},
          title: 'Scan QR code',
          hint: 'Scan a patient wristband or chart',
          showResult: false,
        ),
      ),
    );
  }
}

