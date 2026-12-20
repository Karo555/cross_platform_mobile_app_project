import 'package:material_ui/material_ui.dart';

import '../../../data/models/location.dart';
import '../../../data/models/patient.dart';
import 'status_badge.dart';

/// Opens a bottom drawer for multi-selecting status and location filters.
Future<void> showPatientFilterSheet(
  BuildContext context, {
  required List<Location> locations,
  required Set<PatientStatus> initialStatuses,
  required Set<String> initialLocationIds,
  required ValueChanged<Set<PatientStatus>> onStatusesChanged,
  required ValueChanged<Set<String>> onLocationsChanged,
  required VoidCallback onClear,
}) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  showDragHandle: true,
  builder: (_) => PatientFilterSheet(
    locations: locations,
    initialStatuses: initialStatuses,
    initialLocationIds: initialLocationIds,
    onStatusesChanged: onStatusesChanged,
    onLocationsChanged: onLocationsChanged,
    onClear: onClear,
  ),
);

/// Bottom sheet content with capsule-shaped multi-select filter chips for
/// patient status and location.
class PatientFilterSheet extends StatefulWidget {
  const PatientFilterSheet({
    super.key,
    required this.locations,
    required this.initialStatuses,
    required this.initialLocationIds,
    required this.onStatusesChanged,
    required this.onLocationsChanged,
    required this.onClear,
  });

  final List<Location> locations;
  final Set<PatientStatus> initialStatuses;
  final Set<String> initialLocationIds;
  final ValueChanged<Set<PatientStatus>> onStatusesChanged;
  final ValueChanged<Set<String>> onLocationsChanged;
  final VoidCallback onClear;

  @override
  State<PatientFilterSheet> createState() => _PatientFilterSheetState();
}

class _PatientFilterSheetState extends State<PatientFilterSheet> {
  late Set<PatientStatus> _statuses = Set.of(widget.initialStatuses);
  late Set<String> _locationIds = Set.of(widget.initialLocationIds);

  void _toggleStatus(PatientStatus status) {
    final updated = Set.of(_statuses);
    if (!updated.add(status)) updated.remove(status);
    setState(() => _statuses = updated);
    widget.onStatusesChanged(updated);
  }

  void _toggleLocation(String locationId) {
    final updated = Set.of(_locationIds);
    if (!updated.add(locationId)) updated.remove(locationId);
    setState(() => _locationIds = updated);
    widget.onLocationsChanged(updated);
  }

  void _clearAll() {
    setState(() {
      _statuses = {};
      _locationIds = {};
    });
    widget.onClear();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final hasActiveFilter = _statuses.isNotEmpty || _locationIds.isNotEmpty;

    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(24, 0, 24, 16),
        child: ChipTheme(
          data: ChipTheme.of(context).copyWith(shape: const StadiumBorder()),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text('Filters', style: theme.textTheme.titleMedium),
                  ),
                  if (hasActiveFilter)
                    TextButton(
                      onPressed: _clearAll,
                      child: const Text('Clear'),
                    ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                'Status',
                style: theme.textTheme.titleSmall?.copyWith(
                  color: colors.primary,
                ),
              ),
              const SizedBox(height: 4),
              Wrap(
                spacing: 8,
                runSpacing: 2,
                children: [
                  for (final status in PatientStatus.values)
                    _buildStatusChip(colors, status),
                ],
              ),
              const SizedBox(height: 10),
              Text(
                'Location',
                style: theme.textTheme.titleSmall?.copyWith(
                  color: colors.primary,
                ),
              ),
              const SizedBox(height: 4),
              Wrap(
                spacing: 8,
                runSpacing: 2,
                children: [
                  for (final location in widget.locations)
                    _buildLocationChip(colors, location),
                ],
              ),
              const SizedBox(height: 16),
              FilledButton(
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('Done'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildStatusChip(ColorScheme colors, PatientStatus status) {
    final selected = _statuses.contains(status);
    final (icon, background, foreground) = StatusBadge.styleFor(colors, status);
    return FilterChip(
      avatar: selected ? null : Icon(icon, size: 18, color: foreground),
      label: Text(status.value),
      labelStyle: selected ? TextStyle(color: foreground) : null,
      selected: selected,
      selectedColor: background,
      checkmarkColor: foreground,
      onSelected: (_) => _toggleStatus(status),
    );
  }

  Widget _buildLocationChip(ColorScheme colors, Location location) {
    final selected = _locationIds.contains(location.id);
    return FilterChip(
      avatar: selected
          ? null
          : Icon(Icons.place_outlined, size: 18, color: colors.primary),
      label: Text(location.name),
      labelStyle: selected ? TextStyle(color: colors.onPrimaryContainer) : null,
      selected: selected,
      selectedColor: colors.primaryContainer,
      checkmarkColor: colors.onPrimaryContainer,
      onSelected: (_) => _toggleLocation(location.id),
    );
  }
}
