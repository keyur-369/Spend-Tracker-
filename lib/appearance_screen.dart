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
    final colors = theme.colorScheme;
    final textScaler = MediaQuery.textScalerOf(context);
    final selectorStyle = SegmentedButton.styleFrom(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      side: BorderSide(color: colors.outlineVariant),
      backgroundColor: colors.surfaceContainerLowest,
      foregroundColor: colors.onSurface,
      selectedBackgroundColor: colors.secondaryContainer,
      selectedForegroundColor: colors.onSecondaryContainer,
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
    );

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
                  final stackOptions =
                      constraints.maxWidth < 280 || textScaler.scale(14) > 20;
                  const gap = 12.0;
                  final cardWidth =
                      constraints.maxWidth < 276 || textScaler.scale(14) > 22
                          ? constraints.maxWidth
                          : (constraints.maxWidth - gap) / 2;

                  Widget selector<T>(Map<T, String> options, T value,
                          ValueChanged<T> onChanged) =>
                      SegmentedButton<T>(
                        direction:
                            stackOptions ? Axis.vertical : Axis.horizontal,
                        style: selectorStyle,
                        selectedIcon: const Icon(Icons.check_rounded, size: 16),
                        segments: [
                          for (final entry in options.entries)
                            ButtonSegment(
                              value: entry.key,
                              label: Text(entry.value,
                                  textAlign: TextAlign.center),
                            ),
                        ],
                        selected: {value},
                        onSelectionChanged: (selection) =>
                            onChanged(selection.single),
                      );
                  final sizes = {
                    for (final size in DisplaySize.values) size: size.label
                  };

                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      heading('Appearance mode'),
                      const SizedBox(height: 8),
                      selector(
                        {
                          for (final mode in [
                            ThemeMode.light,
                            ThemeMode.dark,
                            ThemeMode.system
                          ])
                            mode: modeLabel(mode)
                        },
                        appearance.mode,
                        (mode) => _save(context, controller.setMode(mode)),
                      ),
                      const SizedBox(height: 20),
                      heading('App text size'),
                      const SizedBox(height: 8),
                      selector(
                          sizes,
                          controller.sizes.font,
                          (size) =>
                              _save(context, controller.setFontSize(size))),
                      const SizedBox(height: 20),
                      heading('Card size'),
                      const SizedBox(height: 8),
                      selector(
                          sizes,
                          controller.sizes.card,
                          (size) =>
                              _save(context, controller.setCardSize(size))),
                      const SizedBox(height: 24),
                      heading('Color palette'),
                      Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: TextButton(
                          onPressed: appearance.palette == AppPalette.classic
                              ? null
                              : () => _save(
                                    context,
                                    controller.setPalette(AppPalette.classic),
                                  ),
                          child: const Text('Reset to Classic'),
                        ),
                      ),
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
              color: selected ? colors.primary : colors.outlineVariant,
              width: selected ? 2 : 1),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ExcludeSemantics(
                  child: AspectRatio(
                    aspectRatio: 1.65,
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(9),
                      child: CustomPaint(painter: _DashboardPreview(preview)),
                    ),
                  ),
                ),
                const SizedBox(height: 10),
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
                        for (final swatch
                            in palette.previewSwatches(theme.brightness))
                          Expanded(
                              child: ColoredBox(
                                  color: swatch,
                                  child: const SizedBox(height: 12))),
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

class _DashboardPreview extends CustomPainter {
  const _DashboardPreview(this.colors);

  final ColorScheme colors;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint();
    void tile(double x, double y, double w, double h, Color color,
        [double radius = .025]) {
      final rect = Rect.fromLTWH(
          x * size.width, y * size.height, w * size.width, h * size.height);
      canvas.drawRRect(
          RRect.fromRectAndRadius(rect, Radius.circular(radius * size.width)),
          paint..color = color);
    }

    canvas.drawPaint(paint..color = colors.surface);
    tile(.07, .1, .25, .055, colors.onSurface);
    tile(.07, .22, .86, .29, colors.primaryContainer);
    tile(.13, .29, .19, .035, colors.onPrimaryContainer);
    tile(.13, .37, .31, .065, colors.onPrimaryContainer);
    tile(.07, .56, .43, .24, colors.surfaceContainerHighest);
    tile(.54, .56, .39, .24, colors.surfaceContainerHighest);
    for (final (index, height) in [.06, .10, .08, .14].indexed) {
      tile(.13 + index * .075, .75 - height, .048, height, colors.tertiary);
    }
    tile(.60, .62, .22, .035, colors.onSurfaceVariant);
    tile(.60, .70, .14, .035, colors.onSurfaceVariant);
    tile(0, .86, 1, .14, colors.surfaceContainer, 0);
    tile(.16, .905, .14, .045, colors.primary);
    tile(.44, .905, .12, .045, colors.outline);
    tile(.71, .905, .12, .045, colors.outline);
  }

  @override
  bool shouldRepaint(_DashboardPreview oldDelegate) =>
      oldDelegate.colors != colors;
}
