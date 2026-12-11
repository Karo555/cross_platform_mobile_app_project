import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/connectivity.dart';
import '../../../core/widgets/inline_notice.dart';
import '../../../data/models/patient.dart';
import '../../../data/repositories/patient_repository.dart';
import '../providers.dart';

/// Lets a doctor pick a new status for [patient] and confirm it (#19).
///
/// Returns the new status once the backend has accepted it, or null if the
/// doctor cancelled. While the write is in flight the dialog cannot be closed,
/// and if it fails the dialog stays open with the choice kept, so the doctor
/// can try again.
Future<PatientStatus?> showChangeStatusDialog(
  BuildContext context, {
  required Patient patient,
  required String locationName,
}) => showDialog<PatientStatus>(
  context: context,
  builder: (_) =>
      ChangeStatusDialog(patient: patient, locationName: locationName),
);

class ChangeStatusDialog extends ConsumerStatefulWidget {
  const ChangeStatusDialog({
    super.key,
    required this.patient,
    required this.locationName,
  });

  final Patient patient;
  final String locationName;

  @override
  ConsumerState<ChangeStatusDialog> createState() => _ChangeStatusDialogState();
}

enum _Failure { retryable, conflict }

class _ChangeStatusDialogState extends ConsumerState<ChangeStatusDialog> {
  PatientStatus? _selected;
  bool _saving = false;
  _Failure? _failure;

  PatientStatus get _current => widget.patient.status;

  Future<void> _confirm(PatientStatus status) async {
    // A second tap can arrive before the button is redrawn as disabled.
    if (_saving) return;
    setState(() {
      _saving = true;
      _failure = null;
    });
    try {
      await ref
          .read(patientRepositoryProvider)
          .changeStatus(
            widget.patient.patientId,
            status,
            // The version the doctor is looking at, not the latest one: if
            // someone else changed the patient meanwhile, this must fail.
            expectedVersion: widget.patient.version,
          );
    } on PatientConflict {
      _fail(_Failure.conflict);
      return;
    } catch (_) {
      _fail(_Failure.retryable);
      return;
    }
    if (mounted) Navigator.of(context).pop(status);
  }

  void _fail(_Failure failure) {
    if (!mounted) return;
    setState(() {
      _saving = false;
      _failure = failure;
    });
  }

  /// After a conflict: closes the dialog and loads the patient again (#35).
  void _refresh() {
    ref.invalidate(patientProvider(widget.patient.patientId));
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final offline = ref.watch(isOnlineProvider).value == false;
    final conflict = _failure == _Failure.conflict;
    final selected = _selected;
    final canConfirm =
        selected != null && selected != _current && !_saving && !offline;

    return PopScope(
      // Closing mid-write would hide whether the change went through.
      canPop: !_saving,
      child: AlertDialog(
        title: const Text('Change status'),
        // Scrolls instead of overflowing with large text on small screens.
        scrollable: true,
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '${widget.patient.name} · ${widget.patient.patientId}',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 8),
            RadioGroup<PatientStatus>(
              groupValue: selected ?? _current,
              onChanged: (status) {
                if (_saving || conflict || status == null) return;
                setState(() {
                  _selected = status;
                  _failure = null;
                });
              },
              child: Column(
                children: [
                  for (final status in PatientStatus.values)
                    RadioListTile<PatientStatus>(
                      value: status,
                      enabled: !_saving && !conflict,
                      contentPadding: EdgeInsets.zero,
                      title: Text(status.value),
                      subtitle: status == _current
                          ? const Text('Current status')
                          : null,
                    ),
                ],
              ),
            ),
            if (selected != null && selected != _current) ...[
              const SizedBox(height: 8),
              Text(
                '${_current.value} → ${selected.value}',
                semanticsLabel: 'From ${_current.value} to ${selected.value}',
                style: theme.textTheme.titleSmall,
              ),
              const SizedBox(height: 4),
              // Discharged is a status, not a place (docs/schema.md).
              Text(
                'The last recorded location (${widget.locationName}) stays '
                'the same.',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
            ],
            if (offline) ...[
              const SizedBox(height: 12),
              InlineNotice(
                icon: Icons.cloud_off,
                text: 'You are offline. Connect to change the status.',
                color: colors.onSurfaceVariant,
              ),
            ] else if (_failure != null) ...[
              const SizedBox(height: 12),
              InlineNotice(
                icon: Icons.error_outline,
                text: conflict
                    // Retrying cannot help: the status shown here may be out
                    // of date.
                    ? 'This patient was changed by someone else in the '
                          'meantime, so the status was not changed. Refresh '
                          'to see the latest record.'
                    : 'The status was not changed. Try again.',
                color: colors.error,
                liveRegion: true,
              ),
            ],
          ],
        ),
        actions: [
          TextButton(
            onPressed: _saving ? null : () => Navigator.of(context).pop(),
            child: const Text('Cancel'),
          ),
          if (conflict)
            FilledButton(onPressed: _refresh, child: const Text('Refresh'))
          else
            FilledButton(
              onPressed: canConfirm ? () => _confirm(selected) : null,
              child: _saving
                  ? SizedBox.square(
                      dimension: 20,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        semanticsLabel: 'Saving',
                        color: colors.onSurface,
                      ),
                    )
                  : const Text('Confirm'),
            ),
        ],
      ),
    );
  }
}
