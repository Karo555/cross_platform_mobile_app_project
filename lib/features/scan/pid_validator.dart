final _patientIdFormat = RegExp(r'^HPT-[A-Z0-9]{6}$');

/// The normalized patient ID, or null if [raw] is not one.
String? parsePID(String raw) {
  final id = raw.trim().toUpperCase();
  return _patientIdFormat.hasMatch(id) ? id : null;
}
