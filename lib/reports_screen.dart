import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import 'accounts.dart';
import 'app_theme.dart';
import 'dashboard_widgets.dart';
import 'db.dart';
import 'month_report.dart';

class ReportsScreen extends StatefulWidget {
  const ReportsScreen(
      {super.key,
      required this.month,
      required this.version,
      required this.accounts});
  final DateTime month;
  final int version;
  final List<FinanceAccount> accounts;

  @override
  State<ReportsScreen> createState() => _ReportsScreenState();
}

class _ReportsScreenState extends State<ReportsScreen> {
  DateTimeRange? _custom;
  String? _account;
  Set<String> _categories = {};
  late Future<_Report> _data = _load();

  @override
  void didUpdateWidget(ReportsScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.month != widget.month) _custom = null;
    if (_account != null &&
        _account != legacyCash &&
        _account != legacyOnline &&
        !widget.accounts.any((account) => account.id == _account)) {
      _account = null;
    }
    if (oldWidget.version != widget.version ||
        oldWidget.month != widget.month) {
      _data = _load();
    }
  }

  DateTimeRange get _range =>
      _custom ??
      DateTimeRange(
          start: widget.month,
          end: DateTime(widget.month.year, widget.month.month + 1, 0));

  Future<_Report> _load() async {
    final range = _range;
    final account = _account;
    final categories = _categories;
    final custom = _custom != null;
    final start = range.start;
    final end = DateTime(range.end.year, range.end.month, range.end.day + 1);
    final dayCount = _daysBetween(start, end);
    final previousStart = custom
        ? DateTime(start.year, start.month, start.day - dayCount)
        : DateTime(start.year, start.month - 1);
    final results = await Future.wait([
      DB.all(start.millisecondsSinceEpoch, end.millisecondsSinceEpoch),
      DB.all(
          previousStart.millisecondsSinceEpoch, start.millisecondsSinceEpoch),
      if (!custom && account == null && categories.isEmpty)
        DB.bankBalances(start.millisecondsSinceEpoch),
    ]);
    bool matches(Rec row) =>
        (categories.isEmpty || categories.contains(transactionCategory(row))) &&
        (account == null || matchesAccount(row, account));
    final rows = results[0].where(matches).toList();
    final previous = results[1].where(matches);
    final daily = List<double>.filled(dayCount, 0);
    final byAccount = <String, ({double spent, double received})>{};
    var previousSpent = 0.0;
    var previousReceived = 0.0;
    for (final row in previous) {
      if (row['type'] == 'debit') previousSpent += row['amount'] as num;
      if (row['type'] == 'credit') previousReceived += row['amount'] as num;
    }
    for (final row in rows) {
      final type = row['type'];
      if (type != 'debit' && type != 'credit') continue;
      final amount = (row['amount'] as num).toDouble();
      final date = DateTime.fromMillisecondsSinceEpoch(row['date'] as int);
      final id = row['finance_account_id'] as String? ??
          (row['party'] == 'cash' ? legacyCash : legacyOnline);
      final totals = byAccount[id] ?? (spent: 0.0, received: 0.0);
      if (type == 'debit') {
        daily[_daysBetween(start, date)] += amount;
        byAccount[id] =
            (spent: totals.spent + amount, received: totals.received);
      } else {
        byAccount[id] =
            (spent: totals.spent, received: totals.received + amount);
      }
    }
    final pdf = MonthlyReportData.fromTransactions(
      month: start,
      txns: rows,
      balances: results.length == 3 ? results[2] : const [],
      prevNet: previousReceived - previousSpent,
      period: custom ? range : null,
    );
    return (
      pdf: pdf,
      daily: daily,
      byAccount: byAccount,
      previousSpent: previousSpent,
      comparison: custom
          ? 'Previous $dayCount days'
          : DateFormat.MMMM().format(previousStart)
    );
  }

  Future<void> _selectRange() async {
    final result = await showDateRangePicker(
        context: context,
        firstDate: DateTime(1900),
        lastDate: DateTime.now(),
        initialDateRange: _custom);
    if (result != null && mounted) {
      setState(() {
        _custom = result;
        _data = _load();
      });
    }
  }

  Future<void> _changeFilters() async {
    final names = await DB.categories();
    if (!mounted) return;
    final choices = await showTransactionFilters(context,
        categories: names,
        accounts: widget.accounts,
        selectedCategories: _categories,
        account: _account,
        range: _custom);
    if (choices != null && mounted) {
      setState(() {
        _categories = choices.categories;
        _account = choices.account;
        _custom = choices.range;
        _data = _load();
      });
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: Colors.transparent,
        appBar: CurvedGradientAppBar(
            title: 'Reports',
            icon: Icons.bar_chart_rounded,
            automaticallyImplyLeading: false,
            actions: [
              IconButton(
                  onPressed: _changeFilters,
                  tooltip: 'Report filters',
                  icon: const Icon(Icons.filter_alt_outlined))
            ]),
        body: FutureBuilder<_Report>(
            future: _data,
            builder: (context, snapshot) {
              if (snapshot.hasError) {
                return Center(
                    child: TextButton(
                        onPressed: () => setState(() => _data = _load()),
                        child: const Text('Could not load report. Retry')));
              }
              final report = snapshot.data;
              if (snapshot.connectionState != ConnectionState.done ||
                  report == null) {
                return const Center(child: CircularProgressIndicator());
              }
              final theme = Theme.of(context);
              final scheme = theme.colorScheme;
              final colors = FinanceColors.of(context);
              final design = theme.extension<PaletteDesign>();
              final chartSurface =
                  design == null ? null : scheme.surfaceContainerLow;
              final pdf = report.pdf;
              final categories = spendingCategories(pdf.allTxns);
              final categoryColors = resolveCategoryColors(
                scheme,
                categories.expand((c) => c.categories),
                surface: chartSurface,
              );
              final names = {
                for (final account in widget.accounts) account.id: account.name
              };
              final comparisonMax =
                  math.max(pdf.totalSpent, report.previousSpent);
              return ListView(
                  padding: EdgeInsets.fromLTRB(
                      12, 16, 12, 16 + MediaQuery.paddingOf(context).bottom),
                  children: [
                    DashboardPanel(
                        child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                          Wrap(spacing: 8, runSpacing: 4, children: [
                            OutlinedButton.icon(
                                onPressed: _selectRange,
                                icon: const Icon(Icons.date_range_outlined),
                                label: Text(_custom == null
                                    ? DateFormat.yMMMM().format(widget.month)
                                    : dateRangeLabel(_custom!))),
                            if (_custom != null)
                              TextButton(
                                  onPressed: () => setState(() {
                                        _custom = null;
                                        _data = _load();
                                      }),
                                  child: const Text('Use selected month')),
                            FilledButton.tonalIcon(
                                onPressed: pdf.allTxns.isEmpty
                                    ? null
                                    : () => Navigator.push(
                                        context,
                                        MaterialPageRoute<void>(
                                            builder: (_) => MonthReportScreen(
                                                month: pdf.month, data: pdf))),
                                icon: const Icon(Icons.picture_as_pdf_outlined),
                                label: const Text('Export PDF')),
                          ]),
                          if (_account != null || _categories.isNotEmpty)
                            Padding(
                                padding: const EdgeInsets.only(top: 8),
                                child: Text([
                                  if (_account case final String id)
                                    names[id] ?? legacyAccountLabel(id),
                                  if (_categories.isNotEmpty)
                                    _categories.map(categoryLabel).join(', '),
                                ].join(' · '))),
                          const SizedBox(height: 12),
                          Wrap(spacing: 20, runSpacing: 8, children: [
                            _figure(
                                theme, 'Spent', pdf.totalSpent, colors.expense),
                            _figure(theme, 'Received', pdf.totalReceived,
                                colors.income),
                            _figure(theme, 'Net', pdf.net, scheme.onSurface),
                            _figure(
                                theme,
                                'Average daily spending',
                                pdf.totalSpent / report.daily.length,
                                scheme.onSurface),
                          ]),
                        ])),
                    const SizedBox(height: 10),
                    SpendingBreakdown(
                        categories: categories,
                        total: pdf.totalSpent,
                        categoryColors: categoryColors),
                    const SizedBox(height: 10),
                    DashboardPanel(
                        child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                          Text('Daily spending',
                              style: theme.textTheme.titleMedium),
                          const SizedBox(height: 10),
                          if (pdf.totalSpent <= 0)
                            const Text('No spending in this period')
                          else ...[
                            Text(
                                'Peak day  ${dashboardMoney(report.daily.reduce(math.max))}',
                                style: theme.textTheme.bodySmall),
                            const SizedBox(height: 8),
                            Semantics(
                                label: 'Daily spending trend',
                                child: SizedBox(
                                    width: double.infinity,
                                    height: cardDimension(context, 82),
                                    child: CustomPaint(
                                        painter: _DailyTrend(
                                            report.daily,
                                            design == null
                                                ? scheme.primary
                                                : colors.expense,
                                            design?.chartAccent
                                                    .withValues(alpha: .35) ??
                                                scheme.outlineVariant)))),
                            Row(children: [
                              Expanded(
                                  child: Text(
                                      DateFormat.MMMd().format(_range.start),
                                      style: theme.textTheme.bodySmall)),
                              Text(DateFormat.MMMd().format(_range.end),
                                  style: theme.textTheme.bodySmall),
                            ]),
                          ],
                        ])),
                    const SizedBox(height: 10),
                    DashboardPanel(
                        child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                          Text(
                              _custom == null
                                  ? 'Monthly spending comparison'
                                  : 'Spending by period',
                              style: theme.textTheme.titleMedium),
                          const SizedBox(height: 8),
                          _comparison('Selected period', pdf.totalSpent,
                              comparisonMax, scheme.primary),
                          const SizedBox(height: 8),
                          _comparison(report.comparison, report.previousSpent,
                              comparisonMax, scheme.secondary),
                        ])),
                    const SizedBox(height: 10),
                    DashboardPanel(
                        child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                          Text('Account activity',
                              style: theme.textTheme.titleMedium),
                          if (report.byAccount.isEmpty)
                            const Text('No income or expenses in this period'),
                          for (final entry in report.byAccount.entries)
                            ListTile(
                                contentPadding: EdgeInsets.zero,
                                dense: true,
                                title: Text(names[entry.key] ??
                                    legacyAccountLabel(entry.key)),
                                subtitle: Text(
                                    '${dashboardMoney(entry.value.spent)} spent · ${dashboardMoney(entry.value.received)} received')),
                        ])),
                    const SizedBox(height: 10),
                    DashboardPanel(
                        child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                          Text('Highest spending categories',
                              style: theme.textTheme.titleMedium),
                          if (categories.isEmpty)
                            const Text('No categories with spending'),
                          for (final category in categories.take(5))
                            ListTile(
                                contentPadding: EdgeInsets.zero,
                                dense: true,
                                leading: Icon(
                                  Icons.circle,
                                  size: 12,
                                  color: category.categories.length == 1
                                      ? (categoryColors[
                                              category.categories.single] ??
                                          categoryColor(scheme,
                                              category.categories.single))
                                      : otherCategoryColor(scheme,
                                          surface: chartSurface),
                                ),
                                minLeadingWidth: 16,
                                horizontalTitleGap: 10,
                                title: Text(category.label),
                                trailing:
                                    Text(dashboardMoney(category.amount))),
                        ])),
                  ]);
            }),
      );

  Widget _figure(ThemeData theme, String label, double amount, Color color) =>
      Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(label, style: theme.textTheme.bodySmall),
        Text(dashboardMoney(amount),
            style: theme.textTheme.titleLarge?.copyWith(
                fontFeatures: moneyFeatures,
                fontWeight: FontWeight.w700,
                color: color)),
      ]);

  Widget _comparison(String label, double amount, double max, Color color) =>
      Column(children: [
        Row(children: [
          Expanded(child: Text(label)),
          const SizedBox(width: 8),
          Text(dashboardMoney(amount))
        ]),
        const SizedBox(height: 4),
        LinearProgressIndicator(
            value: max == 0 ? 0 : amount / max,
            color: color,
            borderRadius: BorderRadius.circular(4)),
      ]);
}

int _daysBetween(DateTime start, DateTime end) =>
    DateTime.utc(end.year, end.month, end.day)
        .difference(DateTime.utc(start.year, start.month, start.day))
        .inDays;

typedef _Report = ({
  MonthlyReportData pdf,
  List<double> daily,
  Map<String, ({double spent, double received})> byAccount,
  double previousSpent,
  String comparison,
});

class _DailyTrend extends CustomPainter {
  const _DailyTrend(this.daily, this.line, this.grid);
  final List<double> daily;
  final Color line;
  final Color grid;

  @override
  void paint(Canvas canvas, Size size) {
    final max = daily.reduce(math.max);
    if (max <= 0) return;
    final guides = Paint()..color = grid;
    for (final fraction in [0.0, .5, 1.0]) {
      final y = 3 + (size.height - 6) * fraction;
      canvas.drawLine(Offset(0, y), Offset(size.width, y), guides);
    }
    final stroke = Paint()
      ..color = line
      ..strokeWidth = 2
      ..style = PaintingStyle.stroke;
    final path = Path();
    for (var i = 0; i < daily.length; i++) {
      final x = daily.length == 1
          ? size.width / 2
          : i * size.width / (daily.length - 1);
      final y = size.height - 3 - (size.height - 6) * daily[i] / max;
      if (daily.length == 1) {
        canvas.drawCircle(Offset(x, y), 3, guides..color = line);
      } else if (i == 0) {
        path.moveTo(x, y);
      } else {
        path.lineTo(x, y);
      }
    }
    canvas.drawPath(path, stroke);
  }

  @override
  bool shouldRepaint(_DailyTrend oldDelegate) =>
      oldDelegate.daily != daily ||
      oldDelegate.line != line ||
      oldDelegate.grid != grid;
}
