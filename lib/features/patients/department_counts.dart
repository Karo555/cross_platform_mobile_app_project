import '../../data/models/location.dart';
import '../../data/models/patient.dart';

/// How many patients are in one department (#86).
typedef DepartmentCount = ({Location location, int patients});

/// Counts the patients in every one of [locations], in the same order and
/// including those with none.
///
/// Discharged patients are left out: they keep their last `currentLocation`
/// (docs/schema.md) but are no longer there.
///
/// A location that patients refer to but that is not in [locations] is added
/// at the end under its ID, so that no patient silently goes missing.
List<DepartmentCount> countPatientsByDepartment(
  List<Patient> patients,
  List<Location> locations,
) {
  final counts = {for (final location in locations) location.id: 0};
  for (final patient in patients) {
    if (patient.status == PatientStatus.discharged) continue;
    counts.update(patient.currentLocation, (n) => n + 1, ifAbsent: () => 1);
  }

  final names = {for (final location in locations) location.id: location.name};
  return [
    for (final MapEntry(key: id, value: patients) in counts.entries)
      (location: Location(id: id, name: names[id] ?? id), patients: patients),
  ];
}
