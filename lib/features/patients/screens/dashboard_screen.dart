import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/widgets/state_views.dart';
import '../../../data/models/location.dart';
import '../../../data/models/patient.dart';
import '../../../data/repositories/patient_repository.dart';
import '../department_counts.dart';
import '../providers.dart';
import '../widgets/count_tile.dart';
import '../widgets/status_badge.dart';

/// Overview of the whole hospital (#88), for nurses and doctors.
///
/// Counted from the same live patient list as the start screen, so it needs
/// read access to patient records. Discharged patients are not counted
/// anywhere, so the statuses and the departments both add up to the total.
class DashboardBody extends ConsumerWidget {
  const DashboardBody({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final patients = ref.watch(patientsProvider);
    final locations = ref.watch(locationsProvider);

    // Checked first: after an error the previous data is still readable, and
    // counts from it would look up to date.
    if (patients.hasError || locations.hasError) {
      return ErrorState(
        message: 'Could not load the dashboard.',
        onRetry: () {
          ref
            ..invalidate(patientsProvider)
            ..invalidate(locationsProvider);
        },
      );
    }

    final patientList = patients.value;
    final locationList = locations.value;
    if (patientList == null || locationList == null) {
      return const LoadingState(message: 'Loading dashboard...');
    }

    final current = [
      for (final patient in patientList)
        if (patient.status != PatientStatus.discharged) patient,
    ];
    if (current.isEmpty) {
      return const EmptyState(
        title: 'No patients in the hospital',
        message: 'The numbers will appear here once a patient is admitted.',
        icon: Icons.people_outline,
      );
    }
    return _Metrics(patients: current, locations: locationList);
  }
}

class _Metrics extends StatelessWidget {
  const _Metrics({required this.patients, required this.locations});

  /// Without discharged patients.
  final List<Patient> patients;
  final List<Location> locations;

  int _count(PatientStatus status) =>
      patients.where((patient) => patient.status == status).length;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return ListView(
      padding: const EdgeInsets.symmetric(vertical: 16),
      children: [
        _MetricCard(
          label: 'Total patients',
          value: patients.length,
          icon: Icons.people_outline,
          background: colors.primaryContainer,
          foreground: colors.onPrimaryContainer,
        ),
        const _SectionTitle('By status'),
        for (final status in PatientStatus.values)
          if (status != PatientStatus.discharged)
            () {
              final (icon, background, foreground) = statusStyle(
                status,
                colors,
              );
              return CountTile(
                label: status.value,
                patients: _count(status),
                leading: DecoratedBox(
                  decoration: BoxDecoration(
                    color: background,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(6),
                    child: Icon(icon, size: 18, color: foreground),
                  ),
                ),
              );
            }(),
        const _SectionTitle('By department'),
        for (final (:location, :patients) in countPatientsByDepartment(
          patients,
          locations,
        ))
          CountTile(label: location.name, patients: patients),
        const _Footnote('Discharged patients are not counted.'),
      ],
    );
  }
}

/// One headline number.
class _MetricCard extends StatelessWidget {
  const _MetricCard({
    required this.label,
    required this.value,
    required this.icon,
    required this.background,
    required this.foreground,
  });

  final String label;
  final int value;
  final IconData icon;
  final Color background;
  final Color foreground;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    // Screen readers announce the label and the number as one item.
    return MergeSemantics(
      child: Card.filled(
        color: background,
        margin: const EdgeInsets.symmetric(horizontal: 16),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              Icon(icon, color: foreground),
              const SizedBox(width: 16),
              Expanded(
                child: Text(
                  label,
                  style: text.titleMedium?.copyWith(color: foreground),
                ),
              ),
              const SizedBox(width: 16),
              Text(
                '$value',
                style: text.titleLarge?.copyWith(color: foreground),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 24, 16, 4),
      child: Semantics(
        header: true,
        child: Text(text, style: Theme.of(context).textTheme.titleMedium),
      ),
    );
  }
}

class _Footnote extends StatelessWidget {
  const _Footnote(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
      child: Text(
        text,
        style: theme.textTheme.bodyMedium?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
        ),
      ),
    );
  }
}
