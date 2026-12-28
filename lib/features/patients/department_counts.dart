import '../../data/models/hospital_totals.dart';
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
) => departmentCounts(
  HospitalTotals.fromPatients(patients).byLocation,
  locations,
);

/// Names the [counts] per location ID (#92), in the order of [locations] and
/// including those with none. An ID missing from [locations] is added at the
/// end under its ID.
List<DepartmentCount> departmentCounts(
  Map<String, int> counts,
  List<Location> locations,
) {
  final all = {for (final location in locations) location.id: 0, ...counts};
  final names = {for (final location in locations) location.id: location.name};
  return [
    for (final MapEntry(key: id, value: patients) in all.entries)
      (location: Location(id: id, name: names[id] ?? id), patients: patients),
  ];
}
