import 'package:material_ui/material_ui.dart';

/// A row with a name and how many patients it stands for, for example a
/// department (#86) or a status (#88).
class CountTile extends StatelessWidget {
  const CountTile({
    super.key,
    required this.label,
    required this.patients,
    this.leading,
  });

  final String label;
  final int patients;
  final Widget? leading;

  @override
  Widget build(BuildContext context) {
    // Screen readers announce the name and the count as one item.
    return MergeSemantics(
      child: ListTile(
        leading: leading,
        title: Text(label),
        trailing: Text(
          '$patients',
          semanticsLabel: patients == 1 ? '1 patient' : '$patients patients',
          style: Theme.of(context).textTheme.titleLarge,
        ),
      ),
    );
  }
}
