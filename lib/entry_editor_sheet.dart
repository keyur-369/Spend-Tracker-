import 'package:flutter/material.dart';

const entryEditorRadius = BorderRadius.all(Radius.circular(12));

class EntryEditorSheet extends StatelessWidget {
  const EntryEditorSheet({
    super.key,
    required this.title,
    required this.submitLabel,
    required this.onSubmit,
    required this.child,
    this.headerAction,
  });

  final String title;
  final String submitLabel;
  final VoidCallback onSubmit;
  final Widget child;
  final Widget? headerAction;

  static Future<T?> show<T>(BuildContext context, WidgetBuilder builder) =>
      showModalBottomSheet<T>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        showDragHandle: true,
        requestFocus: false,
        constraints: const BoxConstraints(maxWidth: 560),
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
        clipBehavior: Clip.antiAlias,
        builder: builder,
      );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final content = Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  title,
                  style: theme.textTheme.headlineSmall
                      ?.copyWith(fontWeight: FontWeight.w700),
                ),
              ),
              if (headerAction != null) headerAction!,
            ],
          ),
          const SizedBox(height: 12),
          child,
        ],
      ),
    );
    final footer = DecoratedBox(
      decoration: BoxDecoration(
        color: colors.surfaceContainerLow,
        border: Border(top: BorderSide(color: colors.outlineVariant)),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
        child: Row(
          children: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel'),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: FilledButton(
                style: FilledButton.styleFrom(
                  minimumSize: const Size(0, 48),
                  shape: const RoundedRectangleBorder(
                    borderRadius: entryEditorRadius,
                  ),
                ),
                onPressed: onSubmit,
                child: Text(submitLabel),
              ),
            ),
          ],
        ),
      ),
    );

    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        top: false,
        child: LayoutBuilder(
          builder: (context, constraints) {
            if (constraints.maxHeight < 180) {
              return SingleChildScrollView(
                child: Column(children: [content, footer]),
              );
            }
            return Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(child: SingleChildScrollView(child: content)),
                footer,
              ],
            );
          },
        ),
      ),
    );
  }
}

InputDecoration entryEditorField(
  BuildContext context,
  String label, {
  String? hint,
  bool amount = false,
}) {
  final theme = Theme.of(context);
  final colors = theme.colorScheme;
  final border = OutlineInputBorder(
    borderRadius: entryEditorRadius,
    borderSide: BorderSide(color: colors.outlineVariant),
  );
  return InputDecoration(
    labelText: label,
    hintText: hint,
    floatingLabelBehavior: FloatingLabelBehavior.always,
    filled: true,
    fillColor:
        amount ? colors.surfaceContainerLow : colors.surfaceContainerLowest,
    border: border,
    enabledBorder: border,
    prefixIcon: amount
        ? Center(
            widthFactor: 1,
            child: Text(
              '₹',
              style: theme.textTheme.headlineSmall
                  ?.copyWith(color: colors.onSurfaceVariant),
            ),
          )
        : null,
  );
}

class EntryEditorDateTile extends StatelessWidget {
  const EntryEditorDateTile({
    super.key,
    required this.label,
    required this.value,
    required this.onTap,
  });

  final String label;
  final String value;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return ListTile(
      shape: RoundedRectangleBorder(
        borderRadius: entryEditorRadius,
        side: BorderSide(color: colors.outlineVariant),
      ),
      tileColor: colors.surfaceContainerLowest,
      leading: const Icon(Icons.calendar_today_outlined, size: 20),
      title: Text(label),
      subtitle: Text(value),
      trailing: const Icon(Icons.chevron_right),
      onTap: onTap,
    );
  }
}
