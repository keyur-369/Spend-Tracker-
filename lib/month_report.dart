import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import 'app_lock_service.dart';
import 'db.dart';
import 'firebase_sync.dart';
import 'messages.dart';

final _inr =
    NumberFormat.currency(locale: 'en_IN', symbol: '₹', decimalDigits: 0);

String _cap(String s) {
  final t = s.trim();
  if (t.isEmpty || t.contains('@')) return t;
  return t[0].toUpperCase() + t.substring(1);
}

class RemarkRow {
  const RemarkRow({
    required this.name,
    required this.count,
    required this.total,
  });
  final String name;
  final int count;
  final double total;
}

class MonthlyReportData {
  const MonthlyReportData({
    required this.month,
    required this.userName,
    required this.totalReceived,
    required this.totalSpent,
    required this.prevNet,
    required this.spendByRemark,
    required this.receivedBySource,
    required this.topExpenses,
    required this.bankBalances,
    required this.allTxns,
  });

  final DateTime month;
  final String userName;
  final double totalReceived;
  final double totalSpent;
  final double prevNet;
  final List<RemarkRow> spendByRemark;
  final List<RemarkRow> receivedBySource;
  final List<Rec> topExpenses;
  final List<Rec> bankBalances;
  final List<Rec> allTxns;

  double get net => totalReceived - totalSpent;
  double? get savingsRate =>
      totalReceived > 0 ? (net / totalReceived) * 100 : null;
  double closingBalance({required bool includeCarryOver}) =>
      includeCarryOver ? prevNet + net : net;

  static Future<MonthlyReportData> load(DateTime month) async {
    final from = DateTime(month.year, month.month).millisecondsSinceEpoch;
    final to = DateTime(month.year, month.month + 1).millisecondsSinceEpoch;
    final prevFrom =
        DateTime(month.year, month.month - 1).millisecondsSinceEpoch;

    final results = await Future.wait<dynamic>([
      DB.all(from, to),
      DB.bankBalances(from),
      DB.totals(prevFrom, from),
    ]);

    final txns = results[0] as List<Rec>;
    final balances = results[1] as List<Rec>;
    final prevTotals = results[2] as Map<String, double>;

    final prevNet = (prevTotals['credit'] ?? 0) - (prevTotals['debit'] ?? 0);

    var received = 0.0;
    var spent = 0.0;
    final remarkMap = <String, ({int count, double total})>{};
    final recvMap = <String, ({int count, double total})>{};
    final debitTxns = <Rec>[];

    for (final t in txns) {
      final type = t['type'] as String;
      if (type == 'self') continue; // Exclude self transfers from both totals

      final amt = ((t['amount'] as num?) ?? 0).toDouble();
      final remark = (t['remark'] as String?)?.trim();
      final party = (t['party'] as String?)?.trim() ?? '';

      if (type == 'credit') {
        received += amt;
        final key =
            (remark != null && remark.isNotEmpty) ? _cap(remark) : party;
        final prev = recvMap[key] ?? (count: 0, total: 0.0);
        recvMap[key] = (count: prev.count + 1, total: prev.total + amt);
      } else if (type == 'debit') {
        spent += amt;
        debitTxns.add(t);
        final key = (remark != null && remark.isNotEmpty)
            ? _cap(remark)
            : 'Untagged';
        final prev = remarkMap[key] ?? (count: 0, total: 0.0);
        remarkMap[key] = (count: prev.count + 1, total: prev.total + amt);
      }
    }

    final spendRows = remarkMap.entries
        .map((e) => RemarkRow(
            name: e.key, count: e.value.count, total: e.value.total))
        .toList()
      ..sort((a, b) => b.total.compareTo(a.total));

    final recvRows = recvMap.entries
        .map((e) => RemarkRow(
            name: e.key, count: e.value.count, total: e.value.total))
        .toList()
      ..sort((a, b) => b.total.compareTo(a.total));

    debitTxns.sort(
      (a, b) => (((b['amount'] as num?) ?? 0).toDouble())
          .compareTo(((a['amount'] as num?) ?? 0).toDouble()),
    );
    final top5 = debitTxns.take(5).toList();

    final user = CloudSync.currentUser;
    final userName = (user?.displayName?.trim().isNotEmpty ?? false)
        ? user!.displayName!.trim()
        : (user?.email ?? user?.phoneNumber ?? 'Spend Tracker User');

    return MonthlyReportData(
      month: month,
      userName: userName,
      totalReceived: received,
      totalSpent: spent,
      prevNet: prevNet,
      spendByRemark: spendRows,
      receivedBySource: recvRows,
      topExpenses: top5,
      bankBalances: balances,
      allTxns: txns,
    );
  }
}

Future<Uint8List> buildMonthlyReportPdf(
  MonthlyReportData data, {
  bool includeCarryOver = false,
  bool includeAllTransactions = false,
}) async {
  final regularData =
      await rootBundle.load('assets/fonts/NotoSans-Regular.ttf');
  final boldData = await rootBundle.load('assets/fonts/NotoSans-Bold.ttf');
  final regularFont = pw.Font.ttf(regularData);
  final boldFont = pw.Font.ttf(boldData);

  final teal = PdfColor.fromHex('#0F766E');
  final tealLight = PdfColor.fromHex('#E6F4F1');
  final green = PdfColor.fromHex('#16A34A');
  final greenLight = PdfColor.fromHex('#DCFCE7');
  final red = PdfColor.fromHex('#DC2626');
  final redLight = PdfColor.fromHex('#FEE2E2');
  final muted = PdfColor.fromHex('#64748B');
  final border = PdfColor.fromHex('#CBD5E1');
  final surface = PdfColor.fromHex('#F8FAFC');

  final doc = pw.Document(
    theme: pw.ThemeData.withFont(base: regularFont, bold: boldFont),
  );

  final monthTitle = DateFormat('MMMM yyyy').format(data.month);
  final generatedOn = DateFormat('d MMM yyyy').format(DateTime.now());
  final net = data.net;
  final saved = net >= 0;
  final netAbsStr = _inr.format(net.abs());
  final rate = data.savingsRate;
  final rateStr = rate != null ? '${rate.toStringAsFixed(1)}%' : '-';

  final sentence = saved
      ? 'You received ${_inr.format(data.totalReceived)} and spent ${_inr.format(data.totalSpent)}, so $netAbsStr is left.'
      : 'You spent $netAbsStr more than you received this month.';

  doc.addPage(
    pw.MultiPage(
      pageFormat: PdfPageFormat.a4,
      margin: const pw.EdgeInsets.fromLTRB(32, 32, 32, 36),
      footer: (ctx) => pw.Container(
        margin: const pw.EdgeInsets.only(top: 8),
        padding: const pw.EdgeInsets.only(top: 6),
        decoration: pw.BoxDecoration(
          border: pw.Border(top: pw.BorderSide(color: border, width: 0.6)),
        ),
        child: pw.Row(
          mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
          children: [
            pw.Text('Generated by Spend Tracker',
                style: pw.TextStyle(fontSize: 9, color: muted)),
            pw.Text('Page ${ctx.pageNumber} of ${ctx.pagesCount}',
                style: pw.TextStyle(fontSize: 9, color: muted)),
          ],
        ),
      ),
      build: (_) => [
        // Header
        pw.Container(
          padding: const pw.EdgeInsets.all(16),
          decoration: pw.BoxDecoration(
            color: teal,
            borderRadius: pw.BorderRadius.circular(10),
          ),
          child: pw.Row(
            mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  pw.Text('Spend Tracker',
                      style: pw.TextStyle(
                          fontSize: 18,
                          fontWeight: pw.FontWeight.bold,
                          color: PdfColors.white)),
                  pw.SizedBox(height: 3),
                  pw.Text('Monthly Report - $monthTitle',
                      style: const pw.TextStyle(
                          fontSize: 12, color: PdfColors.white)),
                ],
              ),
              pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.end,
                children: [
                  pw.Text(data.userName,
                      style: pw.TextStyle(
                          fontSize: 11,
                          fontWeight: pw.FontWeight.bold,
                          color: PdfColors.white)),
                  pw.SizedBox(height: 3),
                  pw.Text('Generated: $generatedOn',
                      style: const pw.TextStyle(
                          fontSize: 9.5, color: PdfColors.white)),
                ],
              ),
            ],
          ),
        ),
        pw.SizedBox(height: 14),

        // Summary 3 boxes
        pw.Row(
          children: [
            pw.Expanded(
              child: _summaryBox(
                label: 'Received',
                value: _inr.format(data.totalReceived),
                fg: green,
                bg: greenLight,
              ),
            ),
            pw.SizedBox(width: 10),
            pw.Expanded(
              child: _summaryBox(
                label: 'Spent',
                value: _inr.format(data.totalSpent),
                fg: red,
                bg: redLight,
              ),
            ),
            pw.SizedBox(width: 10),
            pw.Expanded(
              child: _summaryBox(
                label: saved ? 'Saved' : 'Overspent',
                value: netAbsStr,
                fg: saved ? green : red,
                bg: saved ? greenLight : redLight,
                extra: 'Savings rate: $rateStr',
              ),
            ),
          ],
        ),
        pw.SizedBox(height: 10),
        pw.Text(sentence,
            style: const pw.TextStyle(fontSize: 10.5, color: PdfColors.black)),

        if (includeCarryOver) ...[
          pw.SizedBox(height: 8),
          pw.Container(
            padding:
                const pw.EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: pw.BoxDecoration(
              color: tealLight,
              borderRadius: pw.BorderRadius.circular(8),
            ),
            child: pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              children: [
                pw.Text(
                  'Carried from previous month: ${_inr.format(data.prevNet)}',
                  style: const pw.TextStyle(fontSize: 10),
                ),
                pw.Text(
                  'Closing balance: ${_inr.format(data.closingBalance(includeCarryOver: true))}',
                  style: pw.TextStyle(
                      fontSize: 10.5,
                      fontWeight: pw.FontWeight.bold,
                      color: teal),
                ),
              ],
            ),
          ),
        ],

        if (data.spendByRemark.isNotEmpty) ...[
          pw.SizedBox(height: 18),
          _sectionTitle('Top Spending Categories', teal),
          pw.SizedBox(height: 8),
          _remarkBars(data.spendByRemark.take(6).toList(), teal, surface),
          pw.SizedBox(height: 18),
          _sectionTitle('Spending by Remark', teal),
          pw.SizedBox(height: 8),
          _spendingTable(data, border, tealLight, surface),
        ],

        if (data.receivedBySource.isNotEmpty) ...[
          pw.SizedBox(height: 18),
          _sectionTitle('Received by Source', teal),
          pw.SizedBox(height: 8),
          _receivedTable(data.receivedBySource, border, tealLight, surface),
        ],

        if (data.topExpenses.isNotEmpty) ...[
          pw.SizedBox(height: 18),
          _sectionTitle('Top 5 Biggest Expenses', teal),
          pw.SizedBox(height: 8),
          _topExpensesTable(data.topExpenses, border, tealLight, red),
        ],

        if (data.bankBalances.isNotEmpty) ...[
          pw.SizedBox(height: 18),
          _sectionTitle('Bank Balances', teal),
          pw.SizedBox(height: 8),
          _bankBalancesTable(data.bankBalances, border, tealLight),
        ],

        if (includeAllTransactions && data.allTxns.isNotEmpty) ...[
          pw.NewPage(),
          _sectionTitle('All Transactions ($monthTitle)', teal),
          pw.SizedBox(height: 8),
          _allTxnsTable(data.allTxns, border, tealLight, green, red),
        ],
      ],
    ),
  );

  return doc.save();
}

pw.Widget _summaryBox({
  required String label,
  required String value,
  required PdfColor fg,
  required PdfColor bg,
  String? extra,
}) {
  return pw.Container(
    padding: const pw.EdgeInsets.all(10),
    decoration: pw.BoxDecoration(
      color: bg,
      borderRadius: pw.BorderRadius.circular(8),
    ),
    child: pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: [
        pw.Text(label, style: pw.TextStyle(fontSize: 9.5, color: fg)),
        pw.SizedBox(height: 3),
        pw.Text(value,
            style: pw.TextStyle(
                fontSize: 15, fontWeight: pw.FontWeight.bold, color: fg)),
        if (extra != null) ...[
          pw.SizedBox(height: 2),
          pw.Text(extra, style: pw.TextStyle(fontSize: 8.5, color: fg)),
        ],
      ],
    ),
  );
}

pw.Widget _sectionTitle(String title, PdfColor teal) => pw.Text(
      title,
      style: pw.TextStyle(
          fontSize: 13, fontWeight: pw.FontWeight.bold, color: teal),
    );

pw.Widget _remarkBars(
  List<RemarkRow> rows,
  PdfColor teal,
  PdfColor trackColor,
) {
  final maxVal = rows.first.total > 0 ? rows.first.total : 1.0;
  return pw.Column(
    children: [
      for (final r in rows)
        pw.Padding(
          padding: const pw.EdgeInsets.only(bottom: 6),
          child: pw.Row(
            children: [
              pw.SizedBox(
                width: 90,
                child: pw.Text(r.name,
                    maxLines: 1, style: const pw.TextStyle(fontSize: 9.5)),
              ),
              pw.Expanded(
                child: pw.LayoutBuilder(
                  builder: (_, constraints) {
                    final fullW = constraints?.maxWidth ?? 200;
                    final barW =
                        ((r.total / maxVal) * fullW).clamp(4.0, fullW);
                    return pw.Stack(
                      children: [
                        pw.Container(
                          width: fullW,
                          height: 10,
                          decoration: pw.BoxDecoration(
                            color: trackColor,
                            borderRadius: pw.BorderRadius.circular(4),
                          ),
                        ),
                        pw.Container(
                          width: barW,
                          height: 10,
                          decoration: pw.BoxDecoration(
                            color: teal,
                            borderRadius: pw.BorderRadius.circular(4),
                          ),
                        ),
                      ],
                    );
                  },
                ),
              ),
              pw.SizedBox(width: 8),
              pw.SizedBox(
                width: 65,
                child: pw.Text(_inr.format(r.total),
                    textAlign: pw.TextAlign.right,
                    style: pw.TextStyle(
                        fontSize: 9.5, fontWeight: pw.FontWeight.bold)),
              ),
            ],
          ),
        ),
    ],
  );
}

pw.Widget _spendingTable(
  MonthlyReportData data,
  PdfColor border,
  PdfColor headerBg,
  PdfColor altBg,
) {
  final totalCount =
      data.spendByRemark.fold<int>(0, (sum, r) => sum + r.count);
  return pw.TableHelper.fromTextArray(
    border: pw.TableBorder.all(color: border, width: 0.5),
    headerDecoration: pw.BoxDecoration(color: headerBg),
    headerStyle: pw.TextStyle(fontSize: 9.5, fontWeight: pw.FontWeight.bold),
    cellStyle: const pw.TextStyle(fontSize: 9.5),
    cellAlignments: {
      0: pw.Alignment.centerLeft,
      1: pw.Alignment.centerRight,
      2: pw.Alignment.centerRight,
      3: pw.Alignment.centerRight,
    },
    headers: ['Remark', 'Payments', 'Total', '% of Spent'],
    data: [
      for (final r in data.spendByRemark)
        [
          r.name,
          '${r.count}',
          _inr.format(r.total),
          data.totalSpent > 0
              ? '${((r.total / data.totalSpent) * 100).toStringAsFixed(1)}%'
              : '-',
        ],
      [
        'Total',
        '$totalCount',
        _inr.format(data.totalSpent),
        data.totalSpent > 0 ? '100%' : '-',
      ],
    ],
  );
}

pw.Widget _receivedTable(
  List<RemarkRow> rows,
  PdfColor border,
  PdfColor headerBg,
  PdfColor altBg,
) {
  return pw.TableHelper.fromTextArray(
    border: pw.TableBorder.all(color: border, width: 0.5),
    headerDecoration: pw.BoxDecoration(color: headerBg),
    headerStyle: pw.TextStyle(fontSize: 9.5, fontWeight: pw.FontWeight.bold),
    cellStyle: const pw.TextStyle(fontSize: 9.5),
    cellAlignments: {
      0: pw.Alignment.centerLeft,
      1: pw.Alignment.centerRight,
      2: pw.Alignment.centerRight,
    },
    headers: ['Source', 'Count', 'Total'],
    data: [
      for (final r in rows) [r.name, '${r.count}', _inr.format(r.total)],
    ],
  );
}

pw.Widget _topExpensesTable(
  List<Rec> rows,
  PdfColor border,
  PdfColor headerBg,
  PdfColor red,
) {
  return pw.TableHelper.fromTextArray(
    border: pw.TableBorder.all(color: border, width: 0.5),
    headerDecoration: pw.BoxDecoration(color: headerBg),
    headerStyle: pw.TextStyle(fontSize: 9.5, fontWeight: pw.FontWeight.bold),
    cellStyle: const pw.TextStyle(fontSize: 9.5),
    cellAlignments: {
      0: pw.Alignment.centerLeft,
      1: pw.Alignment.centerLeft,
      2: pw.Alignment.centerRight,
    },
    headers: ['Date', 'Remark / Payee', 'Amount'],
    data: [
      for (final t in rows)
        [
          DateFormat('d MMM yyyy')
              .format(DateTime.fromMillisecondsSinceEpoch(t['date'] as int)),
          ((t['remark'] as String?)?.trim().isNotEmpty ?? false)
              ? _cap(t['remark'] as String)
              : (t['party'] as String),
          _inr.format(t['amount']),
        ],
    ],
  );
}

pw.Widget _bankBalancesTable(
  List<Rec> balances,
  PdfColor border,
  PdfColor headerBg,
) {
  return pw.TableHelper.fromTextArray(
    border: pw.TableBorder.all(color: border, width: 0.5),
    headerDecoration: pw.BoxDecoration(color: headerBg),
    headerStyle: pw.TextStyle(fontSize: 9.5, fontWeight: pw.FontWeight.bold),
    cellStyle: const pw.TextStyle(fontSize: 9.5),
    cellAlignments: {
      0: pw.Alignment.centerLeft,
      1: pw.Alignment.centerRight,
      2: pw.Alignment.centerRight,
    },
    headers: ['Bank', 'Opening', 'Closing'],
    data: [
      for (final b in balances)
        [
          b['bank_name'] as String,
          _inr.format(b['opening']),
          _inr.format(b['closing']),
        ],
    ],
  );
}

pw.Widget _allTxnsTable(
  List<Rec> txns,
  PdfColor border,
  PdfColor headerBg,
  PdfColor green,
  PdfColor red,
) {
  return pw.TableHelper.fromTextArray(
    border: pw.TableBorder.all(color: border, width: 0.5),
    headerDecoration: pw.BoxDecoration(color: headerBg),
    headerStyle: pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold),
    cellStyle: const pw.TextStyle(fontSize: 8.5),
    cellAlignments: {
      0: pw.Alignment.centerLeft,
      1: pw.Alignment.centerLeft,
      2: pw.Alignment.centerLeft,
      3: pw.Alignment.centerRight,
    },
    headers: ['Date', 'Remark', 'Party', 'Amount'],
    data: [
      for (final t in txns)
        [
          DateFormat('d MMM')
              .format(DateTime.fromMillisecondsSinceEpoch(t['date'] as int)),
          ((t['remark'] as String?)?.trim().isNotEmpty ?? false)
              ? _cap(t['remark'] as String)
              : '-',
          t['party'] as String,
          '${t['type'] == 'debit' ? '-' : (t['type'] == 'credit' ? '+' : '')}${_inr.format(t['amount'])}',
        ],
    ],
  );
}

class MonthReportScreen extends StatefulWidget {
  const MonthReportScreen({super.key, required this.month});

  final DateTime month;

  @override
  State<MonthReportScreen> createState() => _MonthReportScreenState();
}

class _MonthReportScreenState extends State<MonthReportScreen> {
  bool _includeCarryOver = false;
  bool _includeAllTxns = false;
  bool _loading = true;
  String? _error;
  MonthlyReportData? _data;
  Uint8List? _pdfBytes;

  String get _fileName =>
      'SpendTracker_Report_${DateFormat('yyyy-MM').format(widget.month)}.pdf';

  @override
  void initState() {
    super.initState();
    _loadAndBuild();
  }

  Future<void> _loadAndBuild() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final data = _data ?? await MonthlyReportData.load(widget.month);
      final bytes = await buildMonthlyReportPdf(
        data,
        includeCarryOver: _includeCarryOver,
        includeAllTransactions: _includeAllTxns,
      );
      if (!mounted) return;
      setState(() {
        _data = data;
        _pdfBytes = bytes;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = AppMessages.reportBuildError;
      });
    }
  }

  Future<void> _shareReport() async {
    final bytes = _pdfBytes;
    if (bytes == null) return;
    try {
      AppLockService.skipNextLock = true;
      await Printing.sharePdf(bytes: bytes, filename: _fileName);
    } catch (_) {
      _showSnack(AppMessages.reportShareFailed);
    }
  }

  Future<void> _saveToPhone() async {
    final bytes = _pdfBytes;
    if (bytes == null) return;
    try {
      String? savedPath;
      final downloads = Directory('/storage/emulated/0/Download');
      if (await downloads.exists()) {
        try {
          final target = File(p.join(downloads.path, _fileName));
          await target.writeAsBytes(bytes, flush: true);
          savedPath = target.path;
        } catch (_) {}
      }
      if (savedPath == null) {
        AppLockService.skipNextLock = true;
        final uri = await FilePicker.saveFile(
          dialogTitle: 'Save monthly report',
          fileName: _fileName,
          bytes: bytes,
        );
        if (uri == null || !mounted) return;
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            behavior: SnackBarBehavior.floating,
            shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12)),
            content: Text('${AppMessages.reportSaved}: $_fileName'),
            action: SnackBarAction(
              label: 'Open',
              onPressed: () async {
                AppLockService.skipNextLock = true;
                await Printing.sharePdf(bytes: bytes, filename: _fileName);
              },
            ),
          ),
        );
    } catch (_) {
      _showSnack(AppMessages.reportSaveFailed);
    }
  }

  Future<void> _printReport() async {
    final bytes = _pdfBytes;
    if (bytes == null) return;
    try {
      AppLockService.skipNextLock = true;
      await Printing.layoutPdf(
        name: _fileName,
        onLayout: (_) async => bytes,
      );
    } catch (_) {
      _showSnack(AppMessages.reportBuildError);
    }
  }

  void _showSnack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          content: Text(msg),
        ),
      );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final monthLabel = DateFormat('MMMM yyyy').format(widget.month);
    return Scaffold(
      appBar: AppBar(
        title: Text('Report · $monthLabel'),
      ),
      body: Column(
        children: [
          Material(
            color: scheme.surfaceContainerLow,
            child: Column(
              children: [
                SwitchListTile.adaptive(
                  dense: true,
                  title: const Text('Carry over from previous month'),
                  value: _includeCarryOver,
                  onChanged: _loading
                      ? null
                      : (v) {
                          _includeCarryOver = v;
                          _loadAndBuild();
                        },
                ),
                SwitchListTile.adaptive(
                  dense: true,
                  title: const Text('Include all transactions'),
                  value: _includeAllTxns,
                  onChanged: _loading
                      ? null
                      : (v) {
                          _includeAllTxns = v;
                          _loadAndBuild();
                        },
                ),
                const Divider(height: 1),
              ],
            ),
          ),
          Expanded(
            child: _loading
                ? const Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        CircularProgressIndicator(),
                        SizedBox(height: 12),
                        Text(AppMessages.reportGenerating),
                      ],
                    ),
                  )
                : _error != null
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.error_outline_rounded,
                                  size: 40, color: scheme.error),
                              const SizedBox(height: 12),
                              Text(_error!, textAlign: TextAlign.center),
                              const SizedBox(height: 12),
                              FilledButton(
                                onPressed: _loadAndBuild,
                                child: const Text('Try again'),
                              ),
                            ],
                          ),
                        ),
                      )
                    : PdfPreview(
                        build: (_) async => _pdfBytes!,
                        useActions: false,
                        canChangeOrientation: false,
                        canChangePageFormat: false,
                        canDebug: false,
                      ),
          ),
          if (_pdfBytes != null && !_loading)
            SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
                child: Row(
                  children: [
                    Expanded(
                      child: FilledButton.icon(
                        onPressed: _shareReport,
                        icon: const Icon(Icons.share_rounded, size: 18),
                        label: const Text('Share'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: FilledButton.tonalIcon(
                        onPressed: _saveToPhone,
                        icon: const Icon(Icons.download_rounded, size: 18),
                        label: const Text('Save to phone'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    IconButton.filledTonal(
                      tooltip: 'Print',
                      onPressed: _printReport,
                      icon: const Icon(Icons.print_rounded),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}
