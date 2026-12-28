import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/models/history_entry.dart';
import '../../data/models/hospital_totals.dart';
import '../../data/models/patient.dart';
import '../../data/repositories/patient_repository.dart';

/// All patients, ordered by name. Updates by itself when any patient changes.
final patientsProvider = StreamProvider<List<Patient>>(
  (ref) => ref.watch(patientRepositoryProvider).watchPatients(),
);

/// Patients per department and per status, for the dashboard (#88, #92).
/// Updates by itself after every transfer or status change.
final hospitalTotalsProvider = StreamProvider<HospitalTotals>(
  (ref) => ref.watch(patientRepositoryProvider).watchHospitalTotals(),
);

/// One patient by `patientId`, or null if there is none. Updates by itself.
/// Stops listening when no screen shows the patient any more.
final patientProvider = StreamProvider.autoDispose.family<Patient?, String>(
  (ref, patientId) =>
      ref.watch(patientRepositoryProvider).watchPatient(patientId),
);

/// One patient's transfers, newest first. Updates by itself after every new
/// transfer. Stops listening when no screen shows the history any more.
final historyProvider = StreamProvider.autoDispose
    .family<List<HistoryEntry>, String>(
      (ref, patientId) =>
          ref.watch(patientRepositoryProvider).watchHistory(patientId),
    );
