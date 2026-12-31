import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import '../../../core/widgets/state_views.dart';
import '../../../data/repositories/auth_repository.dart';
import '../../../data/repositories/patient_repository.dart';
import '../providers.dart';
import '../widgets/patient_tile.dart';
import 'dashboard_screen.dart';

/// The start screen: every patient with their status and last recorded
/// location. Changes appear by themselves, without a manual refresh (#26).
class PatientListScreen extends ConsumerWidget {
  const PatientListScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final user = ref.watch(authStateProvider).value;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Patients'),
      ),
      drawer: Drawer(
        child: SafeArea(
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      'St Mary Hospital',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                    Text(
                      'Edinburgh',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              const Divider(height: 1),
              const Expanded(child: DashboardBody()),
              const Divider(height: 1),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                child: Row(
                  children: [
                    const Icon(Icons.account_circle),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            user?.email.isNotEmpty == true
                                ? user!.email
                                : 'Unknown user',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          if (user?.role != null)
                            Text(
                              user!.role!.label,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                        ],
                      ),
                    ),
                    IconButton(
                      tooltip: 'Sign out',
                      icon: const Icon(Icons.logout),
                      onPressed: () =>
                          ref.read(authRepositoryProvider).signOut(),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
      body: SafeArea(child: _buildBody(context, ref)),
    );
  }

  Widget _buildBody(BuildContext context, WidgetRef ref) {
    final patients = ref.watch(patientsProvider);
    final locations = ref.watch(locationsProvider);

    // Checked first: after an error the previous list is still readable, and
    // showing it without a warning would look up to date.
    if (patients.hasError || locations.hasError) {
      return ErrorState(
        message: 'Could not load the patient list.',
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
      return const LoadingState(message: 'Loading patients...');
    }
    if (patientList.isEmpty) {
      return const EmptyState(
        title: 'No patients',
        message: 'Admitted patients will appear here.',
        icon: Icons.people_outline,
      );
    }

    final locationNames = {for (final l in locationList) l.id: l.name};
    return ListView.separated(
      itemCount: patientList.length,
      separatorBuilder: (_, _) => const Divider(height: 1),
      itemBuilder: (context, index) {
        final patient = patientList[index];
        return PatientTile(
          patient: patient,
          // The ID is better than nothing if a location is missing.
          locationName:
              locationNames[patient.currentLocation] ?? patient.currentLocation,
          onTap: () => context.push('/patients/${patient.patientId}'),
        );
      },
    );
  }
}
