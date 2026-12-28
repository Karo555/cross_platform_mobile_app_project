import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/widgets/state_views.dart';
import '../../../data/models/app_user.dart';
import '../../../data/models/hospital_totals.dart';
import '../../../data/models/location.dart';
import '../../../data/models/patient.dart';
import '../../../data/repositories/auth_repository.dart';
import '../../../data/repositories/patient_repository.dart';
import '../department_counts.dart';
import '../providers.dart';
import '../widgets/count_tile.dart';

/// Overview of the whole hospital (#88), for nurses, doctors and
/// receptionists (#92).
///
/// Shows the hospital totals (`stats/hospital`), not patient records, so a
/// receptionist can use it too. The rules keep the totals in step with every
/// transfer and status change, so the numbers update by themselves.
/// Discharged patients are not counted anywhere, so the statuses and the
/// departments both add up to the total.
class DashboardScreen extends ConsumerWidget {
  const DashboardScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isReceptionist =
        ref.watch(authStateProvider).value?.role == UserRole.receptionist;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Dashboard'),
        // The dashboard is a receptionist's only screen, so they sign out
        // here. Nurses and doctors come from the patient list, which has it.
        actions: [
          if (isReceptionist)
            IconButton(
              tooltip: 'Sign out',
              icon: const Icon(Icons.logout),
              onPressed: () => ref.read(authRepositoryProvider).signOut(),
            ),
        ],
      ),
      body: SafeArea(child: _buildBody(ref)),
    );
  }

  Widget _buildBody(WidgetRef ref) {
    final totals = ref.watch(hospitalTotalsProvider);
    final locations = ref.watch(locationsProvider);

    // Checked first: after an error the previous data is still readable, and
    // counts from it would look up to date.
    if (totals.hasError || locations.hasError) {
      return ErrorState(
        message: 'Could not load the dashboard.',
        onRetry: () {
          ref
            ..invalidate(hospitalTotalsProvider)
            ..invalidate(locationsProvider);
        },
      );
    }

    final hospital = totals.value;
    final locationList = locations.value;
    if (hospital == null || locationList == null) {
      return const LoadingState(message: 'Loading dashboard...');
    }

    if (hospital.total == 0) {
      return const EmptyState(
        title: 'No patients in the hospital',
        message: 'The numbers will appear here once a patient is admitted.',
        icon: Icons.people_outline,
      );
    }
    return _Metrics(totals: hospital, locations: locationList);
  }
}

class _Metrics extends StatelessWidget {
  const _Metrics({required this.totals, required this.locations});

  final HospitalTotals totals;
  final List<Location> locations;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return ListView(
      padding: const EdgeInsets.symmetric(vertical: 16),
      children: [
        _MetricCard(
          label: 'Patients in the hospital',
          value: totals.total,
          icon: Icons.people_outline,
          background: colors.primaryContainer,
          foreground: colors.onPrimaryContainer,
        ),
        const SizedBox(height: 12),
        _MetricCard(
          label: PatientStatus.readyForDischarge.value,
          value: totals.count(PatientStatus.readyForDischarge),
          icon: Icons.task_alt,
          background: colors.tertiaryContainer,
          foreground: colors.onTertiaryContainer,
        ),
        const _SectionTitle('By status'),
        for (final status in PatientStatus.values)
          if (status != PatientStatus.discharged)
            CountTile(label: status.value, patients: totals.count(status)),
        const _SectionTitle('By department'),
        for (final (:location, :patients) in departmentCounts(
          totals.byLocation,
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
                style: text.headlineMedium?.copyWith(color: foreground),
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
