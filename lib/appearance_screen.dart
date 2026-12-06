import 'package:flutter/material.dart';

import 'app_theme.dart';

class AppearanceScreen extends StatelessWidget {
  const AppearanceScreen({super.key});

  Future<void> _save(BuildContext context, Future<void> saved) async {
    try {
      await saved;
    } catch (_) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Couldn’t save this appearance setting.')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = AppearanceScope.maybeOf(context)!;
    final appearance = controller.value;
    final theme = Theme.of(context);
    final textScaler = MediaQuery.textScalerOf(context);

    Widget heading(String text) => Semantics(
          header: true,
          child: Text(text, style: theme.textTheme.titleMedium),
        );

    return Scaffold(
      appBar: AppBar(title: const Text('Appearance'), titleSpacing: 4),
      body: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 560),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final compact =
                      constraints.maxWidth < 320 || textScaler.scale(14) > 18;
                  const gap = 12.0;
                  final cardWidth = compact
                      ? constraints.maxWidth
                      : (constraints.maxWidth - gap) / 2;

                  Widget sizeControl(DisplaySize value,
                          ValueChanged<DisplaySize> onChanged) =>
                      SegmentedButton<DisplaySize>(
                        direction: compact ? Axis.vertical : Axis.horizontal,
                        segments: [
                          for (final size in DisplaySize.values)
                            ButtonSegment(value: size, label: Text(size.label)),
                        ],
                        selected: {value},
                        onSelectionChanged: (selection) =>
                            onChanged(selection.single),
                      );

                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      heading('Mode'),
                      const SizedBox(height: 12),
                      SegmentedButton<ThemeMode>(
                        direction: compact ? Axis.vertical : Axis.horizontal,
                        segments: const [
                          ButtonSegment(
                              value: ThemeMode.system, label: Text('System')),
                          ButtonSegment(
                              value: ThemeMode.light, label: Text('Light')),
                          ButtonSegment(
                              value: ThemeMode.dark, label: Text('Dark')),
                        ],
                        selected: {appearance.mode},
                        onSelectionChanged: (modes) =>
                            _save(context, controller.setMode(modes.single)),
                      ),
                      const SizedBox(height: 24),
                      heading('App text size'),
                      const SizedBox(height: 8),
                      sizeControl(
                          controller.sizes.font,
                          (size) =>
                              _save(context, controller.setFontSize(size))),
                      const SizedBox(height: 16),
                      heading('Card size'),
                      const SizedBox(height: 8),
                      sizeControl(
                          controller.sizes.card,
                          (size) =>
                              _save(context, controller.setCardSize(size))),
                      const SizedBox(height: 24),
                      heading('Color palette'),
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: gap,
                        runSpacing: gap,
                        children: [
                          for (final palette in AppPalette.values)
                            SizedBox(
                              width: cardWidth,
                              child: _PalettePreview(
                                palette: palette,
                                selected: appearance.palette == palette,
                                onTap: () => _save(
                                    context, controller.setPalette(palette)),
                              ),
                            ),
                        ],
                      ),
                    ],
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _PalettePreview extends StatelessWidget {
  const _PalettePreview(
      {required this.palette, required this.selected, required this.onTap});

  final AppPalette palette;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final preview = palette.scheme(theme.brightness);

    return Semantics(
      selected: selected,
      button: true,
      child: Material(
        color: selected
            ? colors.secondaryContainer
            : colors.surfaceContainerLowest,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(
              color: selected ? colors.primary : colors.outlineVariant),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        palette.label,
                        style: theme.textTheme.titleSmall?.copyWith(
                          color: selected
                              ? colors.onSecondaryContainer
                              : colors.onSurface,
                        ),
                      ),
                    ),
                    if (selected) ...[
                      const SizedBox(width: 4),
                      Icon(Icons.check_rounded,
                          size: 18, color: colors.onSecondaryContainer),
                    ],
                  ],
                ),
                const SizedBox(height: 12),
                ExcludeSemantics(
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(6),
                    child: Row(
                      children: [
                        for (final swatch in [
                          preview.primary,
                          preview.tertiary,
                          preview.primaryContainer
                        ])
                          Expanded(
                              child: ColoredBox(
                                  color: swatch,
                                  child: const SizedBox(height: 24))),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
