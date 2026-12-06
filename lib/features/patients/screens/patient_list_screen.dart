import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/widgets/state_views.dart';
import '../../../data/models/location.dart';
import '../../../data/models/patient.dart';
import '../../../data/repositories/auth_repository.dart';
import '../../../data/repositories/patient_repository.dart';
import '../providers.dart';
import '../widgets/patient_action_sheet.dart';
import '../widgets/patient_filter_sheet.dart';
import '../widgets/patient_search_app_bar.dart';
import '../widgets/patient_tile.dart';

/// The start screen: every patient with their status and last recorded
/// location. Changes appear by themselves, without a manual refresh (#26).
class PatientListScreen extends ConsumerStatefulWidget {
  const PatientListScreen({super.key});

  @override
  ConsumerState<PatientListScreen> createState() => _PatientListScreenState();
}

class _PatientListScreenState extends ConsumerState<PatientListScreen> {
  final _searchController = TextEditingController();
  final _searchFocusNode = FocusNode();
  bool _searchFocused = false;
  String _searchQuery = '';
  Set<PatientStatus> _selectedStatuses = {};
  Set<String> _selectedLocationIds = {};

  @override
  void initState() {
    super.initState();
    _searchFocusNode.addListener(_onSearchFocusChange);
  }

  void _onSearchFocusChange() {
    if (_searchFocused != _searchFocusNode.hasFocus) {
      setState(() => _searchFocused = _searchFocusNode.hasFocus);
    }
  }

  @override
  void dispose() {
    _searchFocusNode
      ..removeListener(_onSearchFocusChange)
      ..dispose();
    _searchController.dispose();
    super.dispose();
  }

  void _closeSearch() {
    _searchController.clear();
    _searchFocusNode.unfocus();
    setState(() {
      _searchFocused = false;
      _searchQuery = '';
    });
  }

  void _clearSearch() {
    _searchController.clear();
    setState(() => _searchQuery = '');
  }

  void _clearFilters() {
    setState(() {
      _selectedStatuses = {};
      _selectedLocationIds = {};
    });
  }

  Future<void> _openFilterSheet(List<Location> locations) =>
      showPatientFilterSheet(
        context,
        locations: locations,
        initialStatuses: _selectedStatuses,
        initialLocationIds: _selectedLocationIds,
        onStatusesChanged: (statuses) =>
            setState(() => _selectedStatuses = statuses),
        onLocationsChanged: (locationIds) =>
            setState(() => _selectedLocationIds = locationIds),
        onClear: _clearFilters,
      );

  List<Patient> _filterPatients(List<Patient> patients) {
    return patients.where((patient) {
      if (_selectedStatuses.isNotEmpty &&
          !_selectedStatuses.contains(patient.status)) {
        return false;
      }
      if (_selectedLocationIds.isNotEmpty &&
          !_selectedLocationIds.contains(patient.currentLocation)) {
        return false;
      }
      if (_searchQuery.isNotEmpty) {
        final idMatches = patient.patientId.toLowerCase().contains(
          _searchQuery,
        );
        final nameMatches = patient.name.toLowerCase().contains(_searchQuery);
        if (!idMatches && !nameMatches) return false;
      }
      return true;
    }).toList();
  }

  @override
  Widget build(BuildContext context) {
    final locationList = ref.watch(locationsProvider).value;
    final activeFilterCount =
        _selectedStatuses.length + _selectedLocationIds.length;

    return Scaffold(
      appBar: PatientSearchAppBar(
        controller: _searchController,
        focusNode: _searchFocusNode,
        isSearching: _searchFocused || _searchQuery.isNotEmpty,
        activeFilterCount: activeFilterCount,
        onQueryChanged: (value) =>
            setState(() => _searchQuery = value.trim().toLowerCase()),
        onClearSearch: _clearSearch,
        onCloseSearch: _closeSearch,
        onSignOut: () => ref.read(authRepositoryProvider).signOut(),
        onOpenFilters: locationList == null
            ? null
            : () => _openFilterSheet(locationList),
      ),
      body: SafeArea(child: _buildBody()),
      floatingActionButton: FloatingActionButton(
        tooltip: 'Find or scan patient',
        onPressed: () => showPatientActionSheet(context),
        child: const Icon(Icons.add),
      ),
    );
  }

  Widget _buildBody() {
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
    final filtered = _filterPatients(patientList);
    final hasFilters =
        _selectedStatuses.isNotEmpty ||
        _selectedLocationIds.isNotEmpty ||
        _searchQuery.isNotEmpty;

    if (filtered.isEmpty) {
      return EmptyState(
        title: 'No matching patients',
        message: hasFilters
            ? 'Try changing your search or filters.'
            : 'Admitted patients will appear here.',
        icon: Icons.search_off,
      );
    }

    return ListView.separated(
      itemCount: filtered.length,
      separatorBuilder: (_, _) => const Divider(height: 1),
      itemBuilder: (context, index) {
        final patient = filtered[index];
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
