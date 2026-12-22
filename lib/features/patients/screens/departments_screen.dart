import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/widgets/state_views.dart';
import '../../../data/repositories/patient_repository.dart';
import '../department_counts.dart';
import '../providers.dart';

/// How many patients are in each department (#86). Counted from the same live
/// patient list as the start screen, so a transfer or status change shows up
/// by itself.
class DepartmentsScreen extends ConsumerWidget {
  const DepartmentsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Scaffold(
      appBar: AppBar(title: const Text('Departments')),
      body: SafeArea(child: _buildBody(context, ref)),
    );
  }

  Widget _buildBody(BuildContext context, WidgetRef ref) {
    final patients = ref.watch(patientsProvider);
    final locations = ref.watch(locationsProvider);

    // Checked first: after an error the previous data is still readable, and
    // counts from it would look up to date.
    if (patients.hasError || locations.hasError) {
      return ErrorState(
        message: 'Could not load the departments.',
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
      return const LoadingState(message: 'Loading departments...');
    }

    final departments = countPatientsByDepartment(patientList, locationList);
    if (departments.isEmpty) {
      return const EmptyState(
        title: 'No departments',
        message: 'Departments will appear here once they are set up.',
        icon: Icons.local_hospital_outlined,
      );
    }

    final theme = Theme.of(context);
    return ListView.separated(
      itemCount: departments.length + 1,
      separatorBuilder: (_, _) => const Divider(height: 1),
      itemBuilder: (context, index) {
        if (index == 0) {
          return Padding(
            padding: const EdgeInsets.all(16),
            child: Text(
              'Patients by last recorded location. '
              'Discharged patients are not counted.',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          );
        }
        final (:location, :patients) = departments[index - 1];
        // Screen readers announce the name and the count as one item.
        return MergeSemantics(
          child: ListTile(
            title: Text(location.name),
            trailing: Text(
              '$patients',
              semanticsLabel: patients == 1
                  ? '1 patient'
                  : '$patients patients',
              style: theme.textTheme.titleLarge,
            ),
          ),
        );
      },
    );
  }
}
