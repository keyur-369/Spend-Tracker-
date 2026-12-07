import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import 'accounts.dart';
import 'app_theme.dart';
import 'db.dart';
import 'theme_palette.dart';

String dashboardMoney(num amount) => CurrencyDisplay.format(amount);

const moneyFeatures = [FontFeature.tabularFigures()];

String transactionCategory(Rec row) {
  final category = (row['remark'] as String?)?.trim();
  return category == null || category.isEmpty ? '' : category;
}

String categoryLabel(String category) => category.isEmpty
    ? 'Untagged'
    : category[0].toUpperCase() + category.substring(1);

String transactionAccount(Rec row, Map<String, String> names) {
  if (names[row['finance_account_id']] case final String name) return name;
  return row['party'] == 'cash' ? 'Cash' : 'Online';
}

typedef CategorySpend = ({String label, Set<String> categories, double amount});

List<CategorySpend> spendingCategories(Iterable<Rec> rows, {int? limit}) {
  final totals = <String, double>{};
  for (final row in rows) {
    if (row['type'] != 'debit') continue;
    final category = transactionCategory(row);
    totals.update(category, (total) => total + (row['amount'] as num),
        ifAbsent: () => (row['amount'] as num).toDouble());
  }
  final sorted = totals.entries.where((e) => e.value > 0).toList()
    ..sort((a, b) {
      final byTotal = b.value.compareTo(a.value);
      return byTotal == 0 ? a.key.compareTo(b.key) : byTotal;
    });
  final keep =
      limit != null && sorted.length > limit ? limit - 1 : sorted.length;
  return [
    for (final entry in sorted.take(keep))
      (
        label: categoryLabel(entry.key),
        categories: {entry.key},
        amount: entry.value
      ),
    if (keep < sorted.length)
      (
        label: 'Other',
        categories: sorted.skip(keep).map((e) => e.key).toSet(),
        amount: sorted.skip(keep).fold(0.0, (sum, e) => sum + e.value)
      ),
  ];
}

const _lightCategoryColors = [
  Color(0xFF6B0010), // Deep maroon/burgundy (highest spend)
  Color(0xFF9B0E26), // Dark crimson
  Color(0xFFDC143C), // Crimson
  Color(0xFFFF2400), // Scarlet
  Color(0xFFF05D5E), // Light coral red
  Color(0xFFFAB2B2), // Soft blush red
];

const _darkCategoryColors = [
  Color(0xFFD61F2C), // Deep crimson (highest spend)
  Color(0xFFEF4444), // Vivid red
  Color(0xFFF56565), // Coral red
  Color(0xFFF98888), // Medium rose red
  Color(0xFFFCA5A5), // Light blush red
  Color(0xFFFEE2E2), // Pale soft red
];

List<Color> categoryPalette(Brightness brightness, {Color? surface}) {
  final dark = brightness == Brightness.dark;
  final palette = dark ? _darkCategoryColors : _lightCategoryColors;
  if (surface == null) return palette;

  // Apply the same blend to the full ramp so spending ranks stay distinct.
  final worst = dark ? palette.first : palette.last;
  final endpoint = dark ? Colors.white : Colors.black;
  final amount = contrastBlendAmount(worst, surface, endpoint, 3);
  if (amount == 0) return palette;
  return [for (final shade in palette) Color.lerp(shade, endpoint, amount)!];
}

Color otherCategoryColor(ColorScheme scheme, {Color? surface}) =>
    surface != null
        ? categoryPalette(scheme.brightness, surface: surface).last
        : scheme.brightness == Brightness.dark
            ? const Color(0xFFFEE2E2)
            : const Color(0xFFEDA6A6);

Color categoryColor(ColorScheme scheme, String category) {
  if (category.isEmpty) return scheme.outline;
  final index =
      category.codeUnits.fold(0, (hash, code) => (hash * 31 + code) % 4);
  return [
    scheme.primary,
    scheme.tertiary,
    scheme.secondary,
    Color.lerp(scheme.primary, scheme.tertiary, .55)!
  ][index];
}

/// Assigns red shades to [categories] ordered from highest spend (darkest)
/// to lowest spend (lightest).
Map<String, Color> resolveCategoryColors(
    ColorScheme scheme, Iterable<String> categories,
    {Color? surface}) {
  final palette = categoryPalette(scheme.brightness, surface: surface);
  final ordered = <String>[];
  final seen = <String>{};
  for (final raw in categories) {
    final normalized = raw.trim().toLowerCase();
    if (seen.add(normalized)) {
      ordered.add(normalized);
    }
  }
  final maxRankedIndex = palette.length - 2; // Reserve last slot for 6th+.
  final byNormalized = <String, Color>{};
  if (ordered.length <= 4) {
    final indices = switch (ordered.length) {
      0 => const <int>[],
      1 => const [0],
      2 => const [0, 3],
      3 => const [0, 2, 4],
      _ => const [0, 1, 3, 4],
    };
    for (var i = 0; i < ordered.length; i++) {
      byNormalized[ordered[i]] = palette[indices[i]];
    }
  } else {
    for (var i = 0; i < ordered.length; i++) {
      if (i <= maxRankedIndex) {
        byNormalized[ordered[i]] = palette[i];
      } else if (ordered.length <= palette.length) {
        byNormalized[ordered[i]] = palette.last;
      } else {
        final t = (i - maxRankedIndex) / (ordered.length - 1 - maxRankedIndex);
        byNormalized[ordered[i]] =
            Color.lerp(palette[maxRankedIndex], palette.last, t)!;
      }
    }
  }
  return {
    for (final raw in categories) raw: byNormalized[raw.trim().toLowerCase()]!,
  };
}

class DashboardPanel extends StatelessWidget {
  const DashboardPanel(
      {super.key,
      required this.child,
      this.padding = const EdgeInsets.all(12),
      this.responsive = true});
  final Widget child;
  final EdgeInsets padding;
  final bool responsive;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final custom = theme.extension<PaletteDesign>() != null;
    return Material(
      color: custom ? scheme.surfaceContainerLow : scheme.surface,
      elevation: 1,
      shadowColor: scheme.shadow.withValues(alpha: .25),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(color: scheme.outlineVariant.withValues(alpha: .65)),
      ),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: responsive ? padding * cardDimension(context, 1) : padding,
        child: responsive
            ? ListTileTheme.merge(
                minVerticalPadding: cardDimension(context, 5), child: child)
            : child,
      ),
    );
  }
}

class MonthlySummaryCard extends StatelessWidget {
  const MonthlySummaryCard(
      {super.key,
      required this.spent,
      required this.received,
      required this.hidden,
      required this.onToggle});

  final double spent;
  final double received;
  final bool hidden;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final background = scheme.brightness == Brightness.dark
        ? scheme.primaryContainer
        : scheme.primary;
    final foreground = scheme.brightness == Brightness.dark
        ? scheme.onPrimaryContainer
        : scheme.onPrimary;
    final custom = theme.extension<PaletteDesign>() != null;
    final finance = FinanceColors.forBrightness(
        ThemeData.estimateBrightnessForColor(background));
    final spentText =
        custom ? ensureContrast(finance.expense, background) : foreground;
    final receivedText =
        custom ? ensureContrast(finance.income, background) : foreground;
    final net = received - spent;
    return Material(
      color: background,
      borderRadius: BorderRadius.circular(20),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        children: [
          PositionedDirectional(
              end: 22,
              top: 22,
              child: ExcludeSemantics(
                child: Icon(Icons.stacked_line_chart_rounded,
                    size: cardDimension(context, 56),
                    color: foreground.withValues(alpha: .12)),
              )),
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 2, 14, 10) *
                cardDimension(context, 1),
            child: DefaultTextStyle.merge(
              style: TextStyle(color: foreground),
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(children: [
                      Expanded(
                          child: Row(children: [
                        const Flexible(
                            child: Text('Net this month',
                                style: TextStyle(fontSize: 16))),
                        IconButton(
                          tooltip: 'How monthly net is calculated',
                          color: foreground,
                          icon: const Icon(Icons.info_outline, size: 18),
                          onPressed: () => showDialog<void>(
                              context: context,
                              builder: (dialog) => AlertDialog(
                                    title: const Text('Net this month'),
                                    content: const Text(
                                        'Money received minus money spent in the selected month. Account transfers are excluded. Your bank statement and account balances appear separately.'),
                                    actions: [
                                      TextButton(
                                          onPressed: () =>
                                              Navigator.pop(dialog),
                                          child: const Text('Done'))
                                    ],
                                  )),
                        ),
                      ])),
                      IconButton(
                        tooltip: hidden
                            ? 'Show summary amounts'
                            : 'Hide summary amounts',
                        color: foreground,
                        onPressed: onToggle,
                        icon: Icon(
                            hidden
                                ? Icons.visibility_off_outlined
                                : Icons.visibility_outlined,
                            size: 19),
                      ),
                    ]),
                    FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: AlignmentDirectional.centerStart,
                        child: Text(hidden ? '••••' : dashboardMoney(net),
                            style: TextStyle(
                                fontSize: cardDimension(context, 30),
                                fontWeight: FontWeight.w700,
                                fontFeatures: moneyFeatures))),
                    Divider(
                        height: cardDimension(context, 12),
                        color: foreground.withValues(alpha: .42)),
                    Row(children: [
                      Expanded(
                          child: _stat(context, 'Spent', spent,
                              Icons.arrow_upward_rounded, spentText)),
                      SizedBox(
                          height: cardDimension(context, 28),
                          child: VerticalDivider(
                              color: foreground.withValues(alpha: .42))),
                      Expanded(
                          child: _stat(context, 'Received', received,
                              Icons.arrow_downward_rounded, receivedText)),
                    ]),
                  ]),
            ),
          ),
        ],
      ),
    );
  }

  Widget _stat(BuildContext context, String label, num amount, IconData icon,
          Color foreground) =>
      Row(children: [
        CircleAvatar(
            radius: cardDimension(context, 14),
            backgroundColor: foreground.withValues(alpha: .17),
            child: Icon(icon, color: foreground, size: 20)),
        const SizedBox(width: 8),
        Expanded(
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
          FittedBox(
              fit: BoxFit.scaleDown,
              alignment: AlignmentDirectional.centerStart,
              child: Text(hidden ? '••••' : dashboardMoney(amount),
                  style: TextStyle(
                      fontSize: cardDimension(context, 16),
                      fontWeight: FontWeight.w700,
                      color: foreground,
                      fontFeatures: moneyFeatures))),
        ])),
      ]);
}

class SpendingBreakdown extends StatelessWidget {
  const SpendingBreakdown(
      {super.key,
      required this.categories,
      required this.total,
      this.categoryColors,
      this.selected = const {},
      this.onCategory,
      this.onReport});
  final List<CategorySpend> categories;
  final double total;
  final Map<String, Color>? categoryColors;
  final Set<String> selected;
  final ValueChanged<Set<String>>? onCategory;
  final VoidCallback? onReport;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final surface = theme.extension<PaletteDesign>() == null
        ? null
        : scheme.surfaceContainerLow;
    final resolvedColors = categoryColors ??
        resolveCategoryColors(
            scheme,
            [
              for (final category in categories)
                if (category.categories.length == 1) category.categories.single,
            ],
            surface: surface);
    final colors = [
      for (final category in categories)
        category.categories.length == 1
            ? (resolvedColors[category.categories.single] ??
                categoryColor(scheme, category.categories.single))
            : otherCategoryColor(scheme, surface: surface),
    ];
    final legend = Column(children: [
      for (var i = 0; i < categories.length; i++)
        Builder(builder: (context) {
          final isSelected = categories[i].categories.every(selected.contains);
          return InkWell(
            borderRadius: BorderRadius.circular(8),
            onTap: onCategory == null
                ? null
                : () => onCategory!(categories[i].categories),
            child: Container(
              decoration: isSelected
                  ? BoxDecoration(
                      color: colors[i].withValues(alpha: .10),
                      borderRadius: BorderRadius.circular(8),
                    )
                  : null,
              padding: const EdgeInsets.symmetric(vertical: 7, horizontal: 4),
              child: Row(children: [
                Icon(isSelected ? Icons.check_circle : Icons.circle,
                    color: colors[i], size: 13),
                const SizedBox(width: 8),
                Expanded(
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                      Text(categories[i].label,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontWeight: FontWeight.w600)),
                      Text(
                          '${(100 * categories[i].amount / total).toStringAsFixed(1)}%',
                          style: theme.textTheme.bodySmall),
                    ])),
                const SizedBox(width: 6),
                ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 100),
                    child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: AlignmentDirectional.centerEnd,
                        child: Text(dashboardMoney(categories[i].amount),
                            maxLines: 1,
                            textAlign: TextAlign.end,
                            style: const TextStyle(
                                fontWeight: FontWeight.w600,
                                fontFeatures: moneyFeatures)))),
              ]),
            ),
          );
        }),
    ]);
    final diameter = cardDimension(context, 118);
    final strokeWidth = (diameter * 0.12).clamp(10.0, 15.0);
    final outerInset = strokeWidth / 2 + 1;
    // Keep center text strictly inside the circular hole with >= 4 px margin.
    final safeInnerDiameter =
        (diameter - 2 * outerInset - strokeWidth - 8).clamp(36.0, diameter);
    final centerBoxWidth = safeInnerDiameter * 0.82;
    final centerBoxHeight = safeInnerDiameter * 0.54;
    final donut = GestureDetector(
        onTapUp: onCategory == null
            ? null
            : (tap) {
                final point =
                    tap.localPosition - Offset(diameter / 2, diameter / 2);
                if (point.distance < diameter / 2 - strokeWidth - 4 ||
                    point.distance > diameter / 2) {
                  return;
                }
                final angle = (math.atan2(point.dy, point.dx) + math.pi / 2) %
                    (2 * math.pi);
                var end = 0.0;
                for (final category in categories) {
                  end += category.amount / total * 2 * math.pi;
                  if (angle < end) {
                    onCategory!(category.categories);
                    return;
                  }
                }
              },
        child: SizedBox.square(
            dimension: diameter,
            child: CustomPaint(
              painter: _Donut([
                for (final category in categories) category.amount / total
              ], colors, strokeWidth: strokeWidth, outerInset: outerInset),
              child: Center(
                  child: SizedBox(
                width: centerBoxWidth,
                height: centerBoxHeight,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: SizedBox(
                    width: centerBoxWidth,
                    child: Column(mainAxisSize: MainAxisSize.min, children: [
                      FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text('Total spent',
                              maxLines: 1,
                              softWrap: false,
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: scheme.onSurfaceVariant,
                                fontSize: 11,
                              ),
                              textAlign: TextAlign.center)),
                      const SizedBox(height: 1),
                      FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(dashboardMoney(total),
                              maxLines: 1,
                              softWrap: false,
                              style: const TextStyle(
                                  fontSize: 17,
                                  fontWeight: FontWeight.w700,
                                  fontFeatures: moneyFeatures))),
                    ]),
                  ),
                ),
              )),
            )));
    return DashboardPanel(child: LayoutBuilder(builder: (context, constraints) {
      final scaledBody = MediaQuery.textScalerOf(context).scale(14);
      final compactHeader = constraints.maxWidth < 295 || scaledBody > 18;
      final stacked = constraints.maxWidth < 280 ||
          constraints.maxWidth - diameter - 14 < 156 ||
          scaledBody > 19;
      final reportButton = onReport == null
          ? null
          : TextButton(
              style: TextButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                minimumSize: const Size(0, 36),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              onPressed: onReport,
              child: const Text('View Report'),
            );
      return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [
              Icon(Icons.donut_large_rounded, color: scheme.primary),
              const SizedBox(width: 8),
              Expanded(
                  child: Text('Spending Breakdown',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleMedium
                          ?.copyWith(fontWeight: FontWeight.w700))),
              if (reportButton != null && !compactHeader) ...[
                const SizedBox(width: 6),
                reportButton,
              ],
            ]),
            if (reportButton != null && compactHeader)
              Align(
                alignment: AlignmentDirectional.centerEnd,
                child: reportButton,
              ),
            if (total <= 0 || categories.isEmpty)
              const Padding(
                  padding: EdgeInsets.symmetric(vertical: 12),
                  child: Text('No expenses for this period'))
            else if (stacked) ...[
              const SizedBox(height: 8),
              Center(child: donut),
              const SizedBox(height: 10),
              legend,
            ] else ...[
              const SizedBox(height: 4),
              Row(children: [
                donut,
                const SizedBox(width: 14),
                Expanded(child: legend)
              ]),
            ],
          ]);
    }));
  }
}

class _Donut extends CustomPainter {
  const _Donut(this.fractions, this.colors,
      {required this.strokeWidth, required this.outerInset});
  final List<double> fractions;
  final List<Color> colors;
  final double strokeWidth;
  final double outerInset;

  @override
  void paint(Canvas canvas, Size size) {
    final bounds = (Offset.zero & size).deflate(outerInset);
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth;
    var start = -math.pi / 2;
    for (var i = 0; i < fractions.length; i++) {
      final sweep = fractions[i] * 2 * math.pi;
      canvas.drawArc(bounds, start, sweep, false, paint..color = colors[i]);
      start += sweep;
    }
  }

  @override
  bool shouldRepaint(_Donut oldDelegate) => true;
}

class DashboardNavigation extends StatelessWidget {
  const DashboardNavigation(
      {super.key,
      required this.index,
      required this.onSelect,
      required this.onAdd,
      this.addTooltip = 'Add transaction',
      this.addKey});
  final int index;
  final ValueChanged<int> onSelect;
  final VoidCallback onAdd;
  final String addTooltip;
  final Key? addKey;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final elevated = index == 0 || index == 1;
    final duration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 180);
    final buttonSize = elevated ? 52.0 : 46.0;
    const barTopOffset = 13.0;
    return SafeArea(
      top: false,
      minimum: const EdgeInsets.fromLTRB(8, 0, 8, 8),
      child: Padding(
        padding: const EdgeInsets.only(top: 4),
        child: Stack(
          alignment: Alignment.topCenter,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: barTopOffset),
              child: DashboardPanel(
                responsive: false,
                padding: const EdgeInsets.all(5),
                child: Row(children: [
                  _tab(context, 0, 'Home', Icons.home_outlined),
                  _tab(context, 1, 'Pay Later', Icons.event_note_outlined),
                  const Expanded(child: SizedBox.shrink()),
                  _tab(context, 2, 'Reports', Icons.bar_chart_rounded),
                  _tab(context, 3, 'Settings', Icons.settings_outlined),
                ]),
              ),
            ),
            AnimatedPositioned(
              duration: duration,
              curve: Curves.easeOutCubic,
              top: elevated ? 0.0 : barTopOffset,
              bottom: 0.0,
              left: 0.0,
              right: 0.0,
              child: AnimatedAlign(
                duration: duration,
                curve: Curves.easeOutCubic,
                alignment: elevated ? Alignment.topCenter : Alignment.center,
                child: AnimatedContainer(
                  duration: duration,
                  curve: Curves.easeOutCubic,
                  width: buttonSize,
                  height: buttonSize,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: scheme.primary,
                    border: Border.all(
                      color: elevated
                          ? scheme.surface.withValues(alpha: .9)
                          : Colors.transparent,
                      width: elevated ? 2 : 0,
                    ),
                    boxShadow: elevated
                        ? [
                            BoxShadow(
                              color: scheme.primary.withValues(alpha: .28),
                              blurRadius: 10,
                              offset: const Offset(0, 4),
                            ),
                            BoxShadow(
                              color: Colors.black.withValues(alpha: .14),
                              blurRadius: 6,
                              offset: const Offset(0, 2),
                            ),
                          ]
                        : const [],
                  ),
                  child: Material(
                    type: MaterialType.transparency,
                    shape: const CircleBorder(),
                    clipBehavior: Clip.antiAlias,
                    child: IconButton(
                      key: addKey,
                      onPressed: onAdd,
                      tooltip: addTooltip,
                      color: scheme.onPrimary,
                      style: IconButton.styleFrom(
                        padding: EdgeInsets.zero,
                        minimumSize: Size.zero,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      icon: const Icon(Icons.add_rounded, size: 26),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _tab(BuildContext context, int tab, String label, IconData icon) {
    final scheme = Theme.of(context).colorScheme;
    final active = index == tab;
    final foreground =
        active ? scheme.onPrimaryContainer : scheme.onSurfaceVariant;
    return Expanded(
        child: Semantics(
      selected: active,
      button: true,
      label: label,
      onTap: () => onSelect(tab),
      child: ExcludeSemantics(
          child: InkWell(
        onTap: () => onSelect(tab),
        borderRadius: BorderRadius.circular(15),
        child: AnimatedContainer(
          duration: MediaQuery.disableAnimationsOf(context)
              ? Duration.zero
              : const Duration(milliseconds: 160),
          padding: const EdgeInsets.symmetric(vertical: 7, horizontal: 2),
          decoration: BoxDecoration(
            color: active ? scheme.primaryContainer : Colors.transparent,
            borderRadius: BorderRadius.circular(15),
          ),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Icon(icon, size: 23, color: foreground),
            const SizedBox(height: 2),
            Text(label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                    color: foreground,
                    fontSize: 11,
                    fontWeight: active ? FontWeight.w700 : FontWeight.w500)),
          ]),
        ),
      )),
    ));
  }
}

class TransactionRow extends StatelessWidget {
  const TransactionRow(
      {super.key,
      required this.row,
      required this.accountNames,
      this.categoryIcon,
      this.onTap,
      this.onLongPress,
      this.selected,
      this.perspective});
  final Rec row;
  final Map<String, String> accountNames;
  final IconData Function(String)? categoryIcon;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final bool? selected;
  final String? perspective;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final finance = FinanceColors.of(context);
    final category = transactionCategory(row);
    final type = row['type'];
    final transfer = type == 'self';
    final expense = type == 'debit';
    final party = row['party'] as String;
    final source = row['finance_account_id'];
    final destination = row['transfer_account_id'];
    final incomingTransfer = perspective != null && perspective == destination;
    final transferSign = perspective == null
        ? ''
        : incomingTransfer
            ? '+'
            : '−';
    final title = transfer
        ? 'Transfer'
        : category.isEmpty
            ? categoryLabel(party)
            : categoryLabel(category);
    final sign = transfer
        ? transferSign
        : expense
            ? '−'
            : '+';
    final color = transfer ? scheme.primary : categoryColor(scheme, category);
    final date = DateTime.fromMillisecondsSinceEpoch(row['date'] as int);
    final payment = transfer
        ? (accountNames[source] != null && accountNames[destination] != null
            ? '${accountNames[source]} → ${accountNames[destination]}'
            : party)
        : transactionAccount(row, accountNames);
    final rowIcon = transfer
        ? Icons.swap_horiz
        : categoryIcon?.call(category) ??
            (expense ? Icons.arrow_upward : Icons.arrow_downward);
    return Material(
      color: selected == true ? scheme.primaryContainer : scheme.surface,
      shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(13),
          side: BorderSide(color: scheme.outlineVariant)),
      clipBehavior: Clip.antiAlias,
      child: ListTile(
        dense: true,
        visualDensity: VisualDensity.compact,
        minVerticalPadding: cardDimension(context, 5),
        minLeadingWidth: 38,
        horizontalTitleGap: 10,
        contentPadding: const EdgeInsets.symmetric(horizontal: 9),
        onTap: onTap,
        onLongPress: onLongPress,
        leading: selected != null
            ? Checkbox(value: selected, onChanged: (_) => onTap?.call())
            : Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                    color: color.withValues(alpha: .13),
                    borderRadius: BorderRadius.circular(11)),
                child: Icon(rowIcon, color: color, size: 20)),
        title: Text(title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
        subtitle: Text('$payment · ${DateFormat('d MMM, h:mm a').format(date)}',
            maxLines: 2, overflow: TextOverflow.ellipsis),
        trailing: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 106),
            child: Text('$sign${dashboardMoney(row['amount'] as num)}',
                textAlign: TextAlign.end,
                style: TextStyle(
                    color: transfer
                        ? scheme.primary
                        : expense
                            ? finance.expense
                            : finance.income,
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    fontFeatures: moneyFeatures))),
      ),
    );
  }
}

typedef TransactionFilters = ({
  Set<String> categories,
  String? account,
  DateTimeRange? range
});

Future<TransactionFilters?> showTransactionFilters(
  BuildContext context, {
  required List<String> categories,
  required List<FinanceAccount> accounts,
  required Set<String> selectedCategories,
  required String? account,
  required DateTimeRange? range,
}) {
  final selected = Set<String>.of(selectedCategories);
  return showDialog<TransactionFilters>(
      context: context,
      builder: (dialog) => StatefulBuilder(
          builder: (context, update) => AlertDialog(
                scrollable: true,
                title: const Text('Transaction filters'),
                content: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      AccountFilterPicker(
                          accounts: accounts,
                          account: account,
                          onChanged: (value) => update(() => account = value)),
                      ListTile(
                          contentPadding: EdgeInsets.zero,
                          title: const Text('Date range'),
                          subtitle: Text(range == null
                              ? 'Selected month'
                              : dateRangeLabel(range!)),
                          trailing: const Icon(Icons.date_range_outlined),
                          onTap: () async {
                            final next = await showDateRangePicker(
                                context: context,
                                firstDate: DateTime(1900),
                                lastDate: DateTime.now(),
                                initialDateRange: range);
                            if (next != null && dialog.mounted) {
                              update(() => range = next);
                            }
                          }),
                      if (range != null)
                        TextButton(
                            onPressed: () => update(() => range = null),
                            child: const Text('Use selected month')),
                      const Text('Categories'),
                      Wrap(spacing: 6, children: [
                        for (final category in {'', ...categories})
                          FilterChip(
                              label: Text(categoryLabel(category)),
                              selected: selected.contains(category),
                              onSelected: (on) => update(() {
                                    if (on) {
                                      selected.add(category);
                                    } else {
                                      selected.remove(category);
                                    }
                                  })),
                      ]),
                    ]),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(dialog,
                          (categories: <String>{}, account: null, range: null)),
                      child: const Text('Clear')),
                  TextButton(
                      onPressed: () => Navigator.pop(dialog),
                      child: const Text('Cancel')),
                  FilledButton(
                      onPressed: () => Navigator.pop(dialog, (
                            categories: selected,
                            account: account,
                            range: range
                          )),
                      child: const Text('Apply')),
                ],
              )));
}

String dateRangeLabel(DateTimeRange range) =>
    '${DateFormat.yMMMd().format(range.start)} – ${DateFormat.yMMMd().format(range.end)}';

class AccountFilterPicker extends StatelessWidget {
  const AccountFilterPicker(
      {super.key,
      required this.accounts,
      required this.account,
      required this.onChanged});
  final List<FinanceAccount> accounts;
  final String? account;
  final ValueChanged<String?> onChanged;

  @override
  Widget build(BuildContext context) => DropdownButtonFormField<String>(
        initialValue: account,
        isExpanded: true,
        decoration: const InputDecoration(labelText: 'Account'),
        items: [
          const DropdownMenuItem(value: null, child: Text('All accounts')),
          const DropdownMenuItem(
              value: legacyCash, child: Text('Cash (unassigned)')),
          const DropdownMenuItem(
              value: legacyOnline, child: Text('Online (unassigned)')),
          for (final a in accounts)
            DropdownMenuItem(
                value: a.id,
                child: Text(a.name, overflow: TextOverflow.ellipsis)),
        ],
        onChanged: onChanged,
      );
}
