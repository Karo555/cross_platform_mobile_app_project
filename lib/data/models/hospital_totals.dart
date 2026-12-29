import 'patient.dart';

/// How many patients are in the hospital, per department and per status
/// (#92). Discharged patients are not counted anywhere, so both add up to
/// [total].
///
/// With Firestore this is the `stats/hospital` document, which the rules keep
/// in step with the patients. Receptionists read only this, never patients.
class HospitalTotals {
  const HospitalTotals({required this.byLocation, required this.byStatus});

  /// Counts [patients], for the demo data and tests, which have no
  /// `stats/hospital` document. Same rule as the rules and the seed script.
  factory HospitalTotals.fromPatients(Iterable<Patient> patients) {
    final byLocation = <String, int>{};
    final byStatus = <PatientStatus, int>{};
    for (final patient in patients) {
      if (patient.status == PatientStatus.discharged) continue;
      byLocation.update(
        patient.currentLocation,
        (n) => n + 1,
        ifAbsent: () => 1,
      );
      byStatus.update(patient.status, (n) => n + 1, ifAbsent: () => 1);
    }
    return HospitalTotals(byLocation: byLocation, byStatus: byStatus);
  }

  /// Patients per location ID. A location without patients may be missing
  /// or 0.
  final Map<String, int> byLocation;

  /// Patients per status, never [PatientStatus.discharged].
  final Map<PatientStatus, int> byStatus;

  /// Patients in the hospital.
  int get total => byStatus.values.fold(0, (sum, n) => sum + n);

  /// Patients with [status]; 0 if there are none.
  int count(PatientStatus status) => byStatus[status] ?? 0;
}
