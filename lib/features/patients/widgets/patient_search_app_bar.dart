import 'package:material_ui/material_ui.dart';

/// Top bar for the patient list with a clickable search field, sign-out /
/// close-search leading button, and a filter drawer button.
class PatientSearchAppBar extends StatelessWidget
    implements PreferredSizeWidget {
  const PatientSearchAppBar({
    super.key,
    required this.controller,
    required this.focusNode,
    required this.isSearching,
    required this.activeFilterCount,
    required this.onQueryChanged,
    required this.onClearSearch,
    required this.onCloseSearch,
    required this.onSignOut,
    required this.onOpenFilters,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final bool isSearching;
  final int activeFilterCount;
  final ValueChanged<String> onQueryChanged;
  final VoidCallback onClearSearch;
  final VoidCallback onCloseSearch;
  final VoidCallback onSignOut;
  final VoidCallback? onOpenFilters;

  @override
  Size get preferredSize => const Size.fromHeight(kToolbarHeight);

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;

    return AppBar(
      leading: isSearching
          ? IconButton(
              tooltip: 'Close search',
              icon: const Icon(Icons.arrow_back),
              onPressed: onCloseSearch,
            )
          : IconButton(
              tooltip: 'Sign out',
              icon: const Icon(Icons.logout),
              onPressed: onSignOut,
            ),
      titleSpacing: 0,
      title: TextField(
        controller: controller,
        focusNode: focusNode,
        textInputAction: TextInputAction.search,
        decoration: InputDecoration(
          hintText: 'Search patients...',
          suffixIcon: controller.text.isNotEmpty
              ? IconButton(
                  tooltip: 'Clear search',
                  icon: const Icon(Icons.clear),
                  onPressed: onClearSearch,
                )
              : const Icon(Icons.search),
          isDense: true,
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 12,
            vertical: 10,
          ),
          border: InputBorder.none,
          enabledBorder: InputBorder.none,
          focusedBorder: UnderlineInputBorder(
            borderSide: BorderSide(color: colors.primary, width: 2),
          ),
        ),
        onChanged: onQueryChanged,
      ),
      actions: [
        IconButton(
          tooltip: 'Filter patients',
          icon: Badge.count(
            count: activeFilterCount,
            isLabelVisible: activeFilterCount > 0,
            child: const Icon(Icons.filter_list),
          ),
          onPressed: onOpenFilters,
        ),
      ],
    );
  }
}
