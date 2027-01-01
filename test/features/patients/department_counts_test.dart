import 'package:flutter_test/flutter_test.dart';
import 'package:patient_tracker/data/models/patient.dart';
import 'package:patient_tracker/features/patients/department_counts.dart';

import '../../support/fake_patient_repository.dart';

void main() {
  group('countPatientsByDepartment', () {
    Map<String, int> count(List<Patient> patients) => {
      for (final d in countPatientsByDepartment(patients, testLocations))
        d.location.name: d.patients,
    };

    test('includes departments without patients, in the given order', () {
      final counts = count([testPatient(), testPatient()]);

      expect(counts, {'Emergency': 0, 'Ward A': 2, 'Radiology': 0});
      expect(counts.keys, ['Emergency', 'Ward A', 'Radiology']);
    });

    test('leaves out only discharged patients', () {
      final counts = count([
        for (final status in PatientStatus.values) testPatient(status: status),
      ]);

      expect(counts['Ward A'], PatientStatus.values.length - 1);
    });

    test('keeps patients whose location is unknown, under its ID', () {
      expect(count([testPatient(location: 'icu')]), {
        'Emergency': 0,
        'Ward A': 0,
        'Radiology': 0,
        'icu': 1,
      });
    });
  });
}
