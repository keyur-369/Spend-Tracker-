import 'dart:async';

import 'package:flutter/material.dart';
import 'package:home_widget/home_widget.dart';
import 'package:intl/intl.dart';
import 'package:quick_actions/quick_actions.dart';

import 'db.dart';
import 'pdf_importer.dart';
import 'sms_parser.dart';
import 'widget_sync.dart';
// SMS auto-sync disabled for now; using PDF statement import & Paste SMS.
// import 'sync.dart';

final _money =
    NumberFormat.currency(locale: 'en_IN', symbol: '₹', decimalDigits: 0);

const _quick = ['tea', 'food', 'petrol', 'grocery', 'recharge', 'mom', 'dad'];

final _red = Colors.red.shade600;
final _green = Colors.green.shade600;

String _cap(String s) {
  if (s.isEmpty || s.contains('@')) return s;
  return s[0].toUpperCase() + s.substring(1);
}

String _amount(Object? v) => _money.format((v as num?) ?? 0);

String _initial(String s) {
  final t = s.trim();
  return t.isEmpty ? '?' : t[0].toUpperCase();
}

IconData _remarkIcon(String remark) {
  switch (remark.toLowerCase().trim()) {
    case 'tea':
      return Icons.local_cafe_rounded;
    case 'food':
      return Icons.restaurant_rounded;
    case 'petrol':
      return Icons.local_gas_station_rounded;
    case 'grocery':
      return Icons.shopping_basket_rounded;
    case 'recharge':
      return Icons.phone_android_rounded;
    case 'mom':
    case 'dad':
      return Icons.favorite_rounded;
    default:
      return Icons.label_rounded;
  }
}

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> with WidgetsBindingObserver {
  DateTime _month = DateTime(DateTime.now().year, DateTime.now().month);
  bool _loading = true;
  int _tab = 0;
  String _untaggedQuery = '';
  int _untaggedSection = 0;
  StreamSubscription<Uri?>? _widgetClickSub;
  bool _addDialogOpen = false;

  double _spentTotal = 0;
  double _recvTotal = 0;
  List<Rec> _byRemark = [];
  Map<String, List<Rec>> _stores = {};
  List<Rec> _recvList = [];
  List<Rec> _untagged = [];
  List<Rec> _all = [];
  List<Rec> _bankBalances = [];

  // 0 = Spent, 1 = Received (swipe or tap toggle to switch)
  int _section = 0;
  int _slideDir = 1;

  void _setSection(int i) {
    if (i == _section) return;
    setState(() {
      _slideDir = i > _section ? 1 : -1;
      _section = i;
    });
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
    unawaited(updateHomeWidget());
    _initShortcuts();
    // SMS auto-sync disabled for now; using PDF statement import & Paste SMS.
    // _init();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _widgetClickSub?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) {
      unawaited(updateHomeWidget());
    }
  }

  Future<void> _initShortcuts() async {
    _widgetClickSub = HomeWidget.widgetClicked.listen(_handleWidgetUri);

    try {
      final initialUri = await HomeWidget.initiallyLaunchedFromHomeWidget();
      if (initialUri != null && mounted) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _handleWidgetUri(initialUri);
        });
      }
    } catch (_) {}

    try {
      const quickActions = QuickActions();
      await quickActions.initialize((shortcutType) {
        if (!mounted) return;
        _handleShortcutType(shortcutType);
      });
      await quickActions.setShortcutItems(const [
        ShortcutItem(
          type: 'add_debit',
          localizedTitle: 'Add spent',
          icon: 'ic_shortcut_spent',
        ),
        ShortcutItem(
          type: 'add_credit',
          localizedTitle: 'Add received',
          icon: 'ic_shortcut_received',
        ),
        ShortcutItem(
          type: 'untagged',
          localizedTitle: 'Untagged',
          icon: 'ic_shortcut_untagged',
        ),
      ]);
    } catch (_) {}
  }

  void _handleShortcutType(String shortcutType) {
    switch (shortcutType) {
      case 'add_debit':
        _handleWidgetUri(Uri.parse('spendtracker://add?type=debit'));
        break;
      case 'add_credit':
        _handleWidgetUri(Uri.parse('spendtracker://add?type=credit'));
        break;
      case 'untagged':
        _handleWidgetUri(Uri.parse('spendtracker://untagged'));
        break;
    }
  }

  void _handleWidgetUri(Uri? uri) {
    if (uri == null || !mounted || uri.scheme != 'spendtracker') return;
    if (uri.host == 'add') {
      final type = uri.queryParameters['type'] == 'credit' ? 'credit' : 'debit';
      _addManual(initialType: type);
    } else if (uri.host == 'untagged') {
      setState(() => _tab = 1);
    }
  }

  /*
  Future<void> _init({bool openSettings = false}) async {
    _isLite = await isLiteFlavor();
    if (_isLite) {
      _smsOk = true;
    } else {
      _smsOk = await syncSms(openSettingsIfPermanentlyDenied: openSettings);
      if (_smsOk) {
        listenNew(onNew: () {
          if (mounted) _load();
        });
      }
    }
    await _load();
  }

  Future<void> _resync() async {
    setState(() => _loading = true);
    await _init(openSettings: true);
  }
  */

  Future<String?> _askPdfPassword({bool wrongPassword = false}) {
    final c = TextEditingController();
    var obscure = true;
    return showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (dialogCtx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          icon: const Icon(Icons.lock_outline_rounded),
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
          title: const Text('PDF is password protected'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (wrongPassword) ...[
                Text(
                  'Incorrect password. Please try again.',
                  style: TextStyle(color: Theme.of(ctx).colorScheme.error),
                ),
                const SizedBox(height: 8),
              ],
              TextField(
                controller: c,
                autofocus: true,
                obscureText: obscure,
                decoration: InputDecoration(
                  hintText: 'Enter statement password',
                  filled: true,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide: BorderSide.none,
                  ),
                  suffixIcon: IconButton(
                    icon: Icon(
                      obscure ? Icons.visibility_off : Icons.visibility,
                    ),
                    onPressed: () => setDialogState(() => obscure = !obscure),
                  ),
                ),
                onSubmitted: (v) => Navigator.pop(dialogCtx, v.trim()),
              ),
            ],
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(dialogCtx),
                child: const Text('Cancel')),
            FilledButton(
                onPressed: () => Navigator.pop(dialogCtx, c.text.trim()),
                child: const Text('Unlock')),
          ],
        ),
      ),
    );
  }

  Future<void> _pasteSms() async {
    final c = TextEditingController();
    final text = await showDialog<String>(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        icon: const Icon(Icons.sms_outlined),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
        title: const Text('Paste SMS'),
        content: TextField(
          controller: c,
          autofocus: true,
          maxLines: 5,
          decoration: InputDecoration(
            hintText: 'Paste bank UPI SMS here',
            filled: true,
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(14),
              borderSide: BorderSide.none,
            ),
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(dialogCtx),
              child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(dialogCtx, c.text.trim()),
              child: const Text('Add')),
        ],
      ),
    );
    if (text == null || text.isEmpty) return;

    final parsed = parseUpiSms(text, DateTime.now().millisecondsSinceEpoch);
    if (parsed == null) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          content: const Text('Could not parse UPI SMS. Try manual entry.'),
        ),
      );
      return;
    }

    await DB.insert(parsed);
    await _load();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        content: Text(
          'Added ${_amount(parsed['amount'])} (${parsed['party']})',
        ),
      ),
    );
  }

  Future<void> _importPdf() async {
    setState(() => _loading = true);
    try {
      final res = await importStatementPdf(askPassword: _askPdfPassword);
      if (!mounted) return;
      if (res.cancelled) {
        setState(() => _loading = false);
        return;
      }
      if (res.latestDateMs != null) {
        final dt = DateTime.fromMillisecondsSinceEpoch(res.latestDateMs!);
        _month = DateTime(dt.year, dt.month);
      }
      await _load();
      if (!mounted) return;
      if (res.isAllDuplicates) {
        await showDialog<void>(
          context: context,
          builder: (ctx) => AlertDialog(
            icon: Icon(Icons.warning_amber_rounded,
                color: Colors.orange.shade700, size: 32),
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
            title: const Text('Duplicate PDF detected'),
            content: Text(
              'All ${res.skippedDuplicates} transactions from this statement are already imported. No duplicate entries were added.',
            ),
            actions: [
              FilledButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('OK'),
              ),
            ],
          ),
        );
        return;
      }

      final parts = <String>[];
      if (res.added > 0) parts.add('${res.added} added');
      if (res.linked > 0) parts.add('${res.linked} linked');
      if (res.mergedSelf > 0) {
        parts.add('${res.mergedSelf} self-transfers merged');
      }
      if (res.skippedDuplicates > 0) {
        parts.add('${res.skippedDuplicates} duplicates skipped');
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          content: Text(parts.isNotEmpty
              ? 'PDF import: ${parts.join(', ')}'
              : 'No transactions found in this PDF'),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _loading = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          content: Text('Could not read PDF: $e'),
        ),
      );
    }
  }

  Future<void> _load() async {
    final from = _month.millisecondsSinceEpoch;
    final to = DateTime(_month.year, _month.month + 1).millisecondsSinceEpoch;

    final totals = await DB.totals(from, to);
    final byRemark = await DB.spendByRemark(from, to);
    final stores = <String, List<Rec>>{};
    for (final r in byRemark) {
      final key = r['remark'] as String;
      stores[key] = await DB.storesInRemark(key, from, to);
    }
    final recv = await DB.received(from, to);
    final untagged = await DB.untagged(from, to);
    final all = await DB.all(from, to);
    final balances = await DB.bankBalances(from);

    if (!mounted) return;
    setState(() {
      _spentTotal = totals['debit'] ?? 0;
      _recvTotal = totals['credit'] ?? 0;
      _byRemark = byRemark;
      _stores = stores;
      _recvList = recv;
      _untagged = untagged;
      _all = all;
      _bankBalances = balances;
      _loading = false;
    });
  }

  void _shift(int d) {
    setState(() {
      _month = DateTime(_month.year, _month.month + d);
      _loading = true;
    });
    _load();
  }

  // ---------- dialogs ----------

  Future<String?> _askRemark(String title, {String? initial}) {
    final c = TextEditingController(text: initial ?? '');
    return showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
        title: Text(title),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              controller: c,
              autofocus: true,
              decoration: InputDecoration(
                hintText: 'e.g. tea, petrol, mom',
                filled: true,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: BorderSide.none,
                ),
              ),
            ),
            const SizedBox(height: 14),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                for (final s in _quick)
                  ActionChip(
                    avatar: Icon(_remarkIcon(s), size: 16),
                    label: Text(_cap(s)),
                    onPressed: () => Navigator.pop(ctx, s),
                  ),
              ],
            ),
          ],
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, c.text),
              child: const Text('Save')),
        ],
      ),
    );
  }

  Future<void> _tag(String party, {String? initial}) async {
    final r = await _askRemark('Remark for $party', initial: initial);
    if (r == null || r.trim().isEmpty) return;
    await DB.setRemark(party, r);
    await _load();
  }

  Future<void> _addManual({String initialType = 'debit'}) async {
    if (_addDialogOpen) return;
    _addDialogOpen = true;
    final amt = TextEditingController();
    final rem = TextEditingController();
    var type = initialType;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
          title: const Text('Add entry'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SegmentedButton<String>(
                segments: const [
                  ButtonSegment(
                      value: 'debit',
                      label: Text('Spent'),
                      icon: Icon(Icons.arrow_upward, size: 16)),
                  ButtonSegment(
                      value: 'credit',
                      label: Text('Received'),
                      icon: Icon(Icons.arrow_downward, size: 16)),
                ],
                selected: {type},
                onSelectionChanged: (s) => setS(() => type = s.first),
              ),
              const SizedBox(height: 16),
              TextField(
                controller: amt,
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                decoration: InputDecoration(
                  labelText: 'Amount',
                  prefixText: '₹ ',
                  filled: true,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide: BorderSide.none,
                  ),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: rem,
                decoration: InputDecoration(
                  labelText: 'Remark (tea, cash from mom...)',
                  filled: true,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide: BorderSide.none,
                  ),
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Cancel')),
            FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('Add')),
          ],
        ),
      ),
    );
    _addDialogOpen = false;
    if (ok != true) return;
    final a = double.tryParse(amt.text.trim());
    if (a == null || a <= 0 || rem.text.trim().isEmpty) return;
    await DB.addManual(a, type, rem.text);
    await _load();
  }

  Future<void> _confirmDelete(Rec t) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        icon: Icon(Icons.delete_outline_rounded, color: _red),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
        title: const Text('Delete this entry?'),
        content: Text('${_amount(t['amount'])} - ${t['party']}'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel')),
          FilledButton(
              style: FilledButton.styleFrom(backgroundColor: _red),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Delete')),
        ],
      ),
    );
    if (ok == true) {
      await DB.delete(t['ref'] as String);
      await _load();
    }
  }

  // ---------- build ----------

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final canNext = _month.isBefore(DateTime(now.year, now.month));
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        centerTitle: true,
        scrolledUnderElevation: 0,
        title: Container(
          decoration: BoxDecoration(
            color: scheme.surfaceContainerHighest.withValues(alpha: 0.6),
            borderRadius: BorderRadius.circular(24),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              IconButton(
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(Icons.chevron_left),
                  onPressed: () => _shift(-1)),
              Text(DateFormat('MMM yyyy').format(_month),
                  style: const TextStyle(
                      fontSize: 16, fontWeight: FontWeight.w700)),
              IconButton(
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(Icons.chevron_right),
                  onPressed: canNext ? () => _shift(1) : null),
            ],
          ),
        ),
        actions: [
          IconButton(
              icon: const Icon(Icons.content_paste_outlined),
              tooltip: 'Paste SMS',
              onPressed: _pasteSms),
          IconButton(
              icon: const Icon(Icons.picture_as_pdf_outlined),
              tooltip: 'Import bank statement PDF',
              onPressed: _importPdf),
        ],
      ),
      body: Stack(
        children: [
          if (_loading)
            const Center(child: CircularProgressIndicator())
          else
            IndexedStack(
              index: _tab,
              children: [_summaryTab(), _untaggedTab(), _allTab()],
            ),
          Positioned(
            left: 20,
            right: 20,
            bottom: 20,
            child: SafeArea(
              top: false,
              child: _floatingBottomBar(),
            ),
          ),
        ],
      ),
    );
  }

  Widget _floatingBottomBar() {
    final scheme = Theme.of(context).colorScheme;
    final hasData = _all.isNotEmpty || _bankBalances.isNotEmpty;
    return Row(
      mainAxisAlignment:
          hasData ? MainAxisAlignment.start : MainAxisAlignment.end,
      children: [
        if (hasData) ...[
          Expanded(
            child: Container(
              padding: const EdgeInsets.all(3),
              decoration: BoxDecoration(
                color: scheme.surface,
                borderRadius: BorderRadius.circular(22),
                border: Border.all(
                    color: scheme.outlineVariant.withValues(alpha: 0.55)),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.1),
                    blurRadius: 14,
                    offset: const Offset(0, 4),
                  ),
                ],
              ),
              child: Row(
                children: [
                  _navItem(
                    index: 0,
                    icon: Icons.pie_chart_outline_rounded,
                    activeIcon: Icons.pie_chart_rounded,
                    label: 'Summary',
                  ),
                  _navItem(
                    index: 1,
                    icon: Icons.label_outline_rounded,
                    activeIcon: Icons.label_rounded,
                    label: 'Untagged',
                    badge: _untagged.length,
                  ),
                  _navItem(
                    index: 2,
                    icon: Icons.receipt_long_outlined,
                    activeIcon: Icons.receipt_long_rounded,
                    label: 'All',
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 8),
        ],
        Material(
          color: scheme.primary,
          elevation: 5,
          shadowColor: scheme.primary.withValues(alpha: 0.35),
          borderRadius: BorderRadius.circular(22),
          child: InkWell(
            borderRadius: BorderRadius.circular(22),
            onTap: _addManual,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.add_rounded, color: scheme.onPrimary, size: 18),
                  const SizedBox(width: 4),
                  Text(
                    'Add',
                    style: TextStyle(
                      color: scheme.onPrimary,
                      fontWeight: FontWeight.w700,
                      fontSize: 13,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _navItem({
    required int index,
    required IconData icon,
    required IconData activeIcon,
    required String label,
    int badge = 0,
  }) {
    final scheme = Theme.of(context).colorScheme;
    final selected = _tab == index;
    return Expanded(
      child: GestureDetector(
        onTap: () => setState(() => _tab = index),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOutCubic,
          padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 2),
          decoration: BoxDecoration(
            color: selected ? scheme.primaryContainer : Colors.transparent,
            borderRadius: BorderRadius.circular(18),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Stack(
                clipBehavior: Clip.none,
                children: [
                  Icon(
                    selected ? activeIcon : icon,
                    size: 18,
                    color: selected
                        ? scheme.onPrimaryContainer
                        : scheme.onSurfaceVariant,
                  ),
                  if (badge > 0)
                    Positioned(
                      right: -11,
                      top: -4,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 4, vertical: 1),
                        decoration: BoxDecoration(
                          color: _red,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          badge > 99 ? '99+' : '$badge',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 9,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 1),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 10,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  color: selected
                      ? scheme.onPrimaryContainer
                      : scheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ---------- tabs ----------

  Widget _summaryTab() {
    final scheme = Theme.of(context).colorScheme;
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
        children: [
          _heroCard(),
          if (_all.isEmpty) ...[
            const SizedBox(height: 16),
            Card(
              elevation: 0,
              margin: EdgeInsets.zero,
              color: scheme.primaryContainer.withValues(alpha: 0.45),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(20)),
              child: Padding(
                padding: const EdgeInsets.all(18),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.all(8),
                          decoration: BoxDecoration(
                            color: scheme.primary.withValues(alpha: 0.15),
                            shape: BoxShape.circle,
                          ),
                          child: Icon(Icons.picture_as_pdf_rounded,
                              color: scheme.primary, size: 20),
                        ),
                        const SizedBox(width: 10),
                        Text(
                          'Import bank statement',
                          style: Theme.of(context)
                              .textTheme
                              .titleMedium
                              ?.copyWith(fontWeight: FontWeight.w700),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Text(
                      'Select your bank statement PDF (supports password-protected PDFs) or paste a UPI SMS to track expenses.',
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                    ),
                    const SizedBox(height: 14),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        FilledButton.icon(
                          onPressed: _importPdf,
                          icon: const Icon(Icons.upload_file_rounded, size: 18),
                          label: const Text('Import PDF'),
                        ),
                        FilledButton.tonalIcon(
                          onPressed: _pasteSms,
                          icon:
                              const Icon(Icons.content_paste_rounded, size: 18),
                          label: const Text('Paste SMS'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ],
          const SizedBox(height: 20),
          _sectionToggle(),
          const SizedBox(height: 12),
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onHorizontalDragEnd: (d) {
              final v = d.primaryVelocity ?? 0;
              if (v < -250) _setSection(1);
              if (v > 250) _setSection(0);
            },
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 240),
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 280),
                switchInCurve: Curves.easeOutCubic,
                switchOutCurve: Curves.easeInCubic,
                transitionBuilder: (child, anim) {
                  final incoming = child.key == ValueKey<int>(_section);
                  final begin = Offset(
                      incoming ? _slideDir * 0.25 : -_slideDir * 0.25, 0);
                  return FadeTransition(
                    opacity: anim,
                    child: SlideTransition(
                      position: Tween<Offset>(begin: begin, end: Offset.zero)
                          .animate(anim),
                      child: child,
                    ),
                  );
                },
                child: Column(
                  key: ValueKey<int>(_section),
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: _section == 0
                      ? [
                          if (_byRemark.isEmpty)
                            _empty('No tagged spending this month'),
                          for (final r in _byRemark) _remarkCard(r),
                        ]
                      : [
                          if (_recvList.isEmpty)
                            _empty('No money received this month'),
                          for (final r in _recvList) _recvCard(r),
                        ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _sectionToggle() {
    final scheme = Theme.of(context).colorScheme;
    Widget item(int i, String label, IconData icon, Color color, double total) {
      final selected = _section == i;
      return Expanded(
        child: GestureDetector(
          onTap: () => _setSection(i),
          behavior: HitTestBehavior.opaque,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 250),
            curve: Curves.easeOut,
            padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 8),
            decoration: BoxDecoration(
              color: selected ? scheme.surface : Colors.transparent,
              borderRadius: BorderRadius.circular(16),
              boxShadow: selected
                  ? [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.08),
                        blurRadius: 8,
                        offset: const Offset(0, 2),
                      ),
                    ]
                  : null,
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(icon,
                    size: 18,
                    color: selected ? color : scheme.onSurfaceVariant),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    label,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontWeight: FontWeight.w700,
                      color: selected ? color : scheme.onSurfaceVariant,
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                Text(
                  _money.format(total),
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: selected ? color : scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest.withValues(alpha: 0.7),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        children: [
          item(0, 'Spent', Icons.arrow_upward_rounded, _red, _spentTotal),
          item(1, 'Received', Icons.arrow_downward_rounded, _green, _recvTotal),
        ],
      ),
    );
  }

  Widget _untaggedTab() {
    final scheme = Theme.of(context).colorScheme;
    if (_untagged.isEmpty) {
      return _emptyCenter('All payments are tagged', Icons.task_alt_rounded);
    }

    final query = _untaggedQuery.trim().toLowerCase();
    final filtered = query.isEmpty
        ? _untagged
        : _untagged
            .where((u) => (u['party'] as String).toLowerCase().contains(query))
            .toList();

    final paidList = filtered
        .where((u) => (((u['debit'] as num?) ?? 0).toDouble()) > 0)
        .toList();
    final recvList = filtered
        .where((u) => (((u['credit'] as num?) ?? 0).toDouble()) > 0)
        .toList();
    final activeList = _untaggedSection == 0 ? paidList : recvList;

    return RefreshIndicator(
      onRefresh: _load,
      child: GestureDetector(
        onHorizontalDragEnd: (d) {
          final v = d.primaryVelocity ?? 0;
          if (v < -250 && _untaggedSection == 0) {
            setState(() => _untaggedSection = 1);
          } else if (v > 250 && _untaggedSection == 1) {
            setState(() => _untaggedSection = 0);
          }
        },
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 96),
          children: [
            TextField(
              onChanged: (v) => setState(() => _untaggedQuery = v),
              decoration: InputDecoration(
                hintText: 'Search ${_untagged.length} untagged payees...',
                prefixIcon: const Icon(Icons.search_rounded, size: 20),
                isDense: true,
                filled: true,
                fillColor:
                    scheme.surfaceContainerHighest.withValues(alpha: 0.45),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: BorderSide.none,
                ),
              ),
            ),
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.all(4),
              decoration: BoxDecoration(
                color: scheme.surfaceContainerHighest.withValues(alpha: 0.6),
                borderRadius: BorderRadius.circular(16),
              ),
              child: Row(
                children: [
                  _untaggedPill(
                    index: 0,
                    label: 'Paid (${paidList.length})',
                    icon: Icons.arrow_upward_rounded,
                    activeColor: _red,
                  ),
                  _untaggedPill(
                    index: 1,
                    label: 'Received (${recvList.length})',
                    icon: Icons.arrow_downward_rounded,
                    activeColor: _green,
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            if (activeList.isEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 32),
                child: Center(
                  child: Text(
                    query.isNotEmpty
                        ? 'No matching payees'
                        : _untaggedSection == 0
                            ? 'No untagged paid entries'
                            : 'No untagged received entries',
                    style: TextStyle(color: Theme.of(context).hintColor),
                  ),
                ),
              ),
            for (final u in activeList) _untaggedCard(u),
          ],
        ),
      ),
    );
  }

  Widget _untaggedPill({
    required int index,
    required String label,
    required IconData icon,
    required Color activeColor,
  }) {
    final scheme = Theme.of(context).colorScheme;
    final selected = _untaggedSection == index;
    return Expanded(
      child: GestureDetector(
        onTap: () => setState(() => _untaggedSection = index),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOutCubic,
          padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 10),
          decoration: BoxDecoration(
            color: selected ? scheme.surface : Colors.transparent,
            borderRadius: BorderRadius.circular(12),
            boxShadow: selected
                ? [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.06),
                      blurRadius: 6,
                      offset: const Offset(0, 2),
                    ),
                  ]
                : null,
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon,
                  size: 16,
                  color: selected ? activeColor : scheme.onSurfaceVariant),
              const SizedBox(width: 6),
              Text(
                label,
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  color: selected ? scheme.onSurface : scheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _untaggedCard(Rec u) {
    final scheme = Theme.of(context).colorScheme;
    final party = u['party'] as String;
    final debit = ((u['debit'] as num?) ?? 0).toDouble();
    final credit = ((u['credit'] as num?) ?? 0).toDouble();
    final cnt = (u['cnt'] as int?) ?? 0;

    return Card(
      elevation: 0,
      margin: const EdgeInsets.only(bottom: 10),
      color: scheme.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.5)),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => _tag(party),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  CircleAvatar(
                    radius: 18,
                    backgroundColor: scheme.secondaryContainer,
                    foregroundColor: scheme.onSecondaryContainer,
                    child: Text(_initial(party),
                        style: const TextStyle(fontWeight: FontWeight.w700)),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      party,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontWeight: FontWeight.w600,
                        fontSize: 14.5,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        if (debit > 0)
                          _amountBadge('Paid ${_amount(debit)}', _red),
                        if (credit > 0)
                          _amountBadge('Received ${_amount(credit)}', _green),
                        Text(
                          '$cnt ${cnt == 1 ? 'txn' : 'txns'}',
                          style: TextStyle(
                            fontSize: 12,
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  FilledButton.tonalIcon(
                    style: FilledButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 8),
                    ),
                    onPressed: () => _tag(party),
                    icon: const Icon(Icons.label_outline_rounded, size: 16),
                    label: const Text('Tag'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _amountBadge(String text, Color color) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.1),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Text(
          text,
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w700,
            color: color,
          ),
        ),
      );

  Widget _allTab() {
    final scheme = Theme.of(context).colorScheme;
    if (_all.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  color: scheme.surfaceContainerHighest,
                  shape: BoxShape.circle,
                ),
                child: Icon(Icons.receipt_long_outlined,
                    size: 40, color: Theme.of(context).hintColor),
              ),
              const SizedBox(height: 16),
              Text('No transactions this month',
                  style: TextStyle(
                      fontSize: 16, color: Theme.of(context).hintColor)),
              const SizedBox(height: 16),
              FilledButton.tonalIcon(
                onPressed: _importPdf,
                icon: const Icon(Icons.picture_as_pdf_outlined, size: 18),
                label: const Text('Import Statement PDF'),
              ),
            ],
          ),
        ),
      );
    }

    // Group by day: insert a date header whenever the day changes.
    final items = <Object>[];
    String? lastDay;
    for (final t in _all) {
      final d = DateTime.fromMillisecondsSinceEpoch(t['date'] as int);
      final key = DateFormat('yyyyMMdd').format(d);
      if (key != lastDay) {
        items.add(DateFormat('EEE, d MMM yyyy').format(d));
        lastDay = key;
      }
      items.add(t);
    }

    return RefreshIndicator(
      onRefresh: _load,
      child: ListView.builder(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 96),
        itemCount: items.length,
        itemBuilder: (_, i) {
          final item = items[i];
          if (item is String) {
            return Padding(
              padding: const EdgeInsets.fromLTRB(4, 16, 4, 6),
              child: Text(
                item,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.4,
                  color: scheme.onSurfaceVariant,
                ),
              ),
            );
          }
          final t = item as Rec;
          final type = t['type'] as String;
          final isSelf = type == 'self';
          final debit = type == 'debit';
          final color = isSelf ? scheme.primary : (debit ? _red : _green);
          final remark = t['remark'] as String?;
          final date = DateTime.fromMillisecondsSinceEpoch(t['date'] as int);
          final dateLabel = (date.hour == 0 && date.minute == 0)
              ? DateFormat('d MMM yyyy').format(date)
              : DateFormat('d MMM, h:mm a').format(date);
          return Card(
            elevation: 0,
            margin: const EdgeInsets.only(bottom: 8),
            color: scheme.surfaceContainerLow,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
              side: BorderSide(
                  color: scheme.outlineVariant.withValues(alpha: 0.4)),
            ),
            clipBehavior: Clip.antiAlias,
            child: ListTile(
              onTap: isSelf
                  ? null
                  : () => _tag(t['party'] as String, initial: remark),
              onLongPress: () => _confirmDelete(t),
              contentPadding:
                  const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
              leading: CircleAvatar(
                backgroundColor: color.withValues(alpha: 0.12),
                child: Icon(
                    isSelf
                        ? Icons.swap_horiz_rounded
                        : remark != null
                            ? _remarkIcon(remark)
                            : (debit
                                ? Icons.arrow_upward
                                : Icons.arrow_downward),
                    color: color,
                    size: 20),
              ),
              title: Text(
                  isSelf
                      ? 'Self Transfer'
                      : (remark != null ? _cap(remark) : t['party'] as String),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w600)),
              subtitle: Text('${t['party']} · $dateLabel',
                  maxLines: 1, overflow: TextOverflow.ellipsis),
              trailing: Text(
                '${isSelf ? '' : (debit ? '-' : '+')}${_amount(t['amount'])}',
                style: TextStyle(
                    fontSize: 15, fontWeight: FontWeight.w700, color: color),
              ),
            ),
          );
        },
      ),
    );
  }

  // ---------- small widgets ----------

  Widget _heroCard() {
    final scheme = Theme.of(context).colorScheme;
    final net = _recvTotal - _spentTotal;
    final netText = '${net < 0 ? '-' : ''}${_money.format(net.abs())}';
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(20),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [scheme.primary, scheme.tertiary],
        ),
        boxShadow: [
          BoxShadow(
            color: scheme.primary.withValues(alpha: 0.22),
            blurRadius: 14,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Text('Net this month',
                  style: TextStyle(
                      fontSize: 13,
                      color: scheme.onPrimary.withValues(alpha: 0.85),
                      fontWeight: FontWeight.w500)),
              const SizedBox(width: 8),
              Flexible(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(netText,
                      style: TextStyle(
                          color: scheme.onPrimary,
                          fontSize: 24,
                          fontWeight: FontWeight.w800)),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                  child: _totalChip(
                      'Spent', _spentTotal, Icons.arrow_upward_rounded)),
              const SizedBox(width: 8),
              Expanded(
                  child: _totalChip(
                      'Received', _recvTotal, Icons.arrow_downward_rounded)),
            ],
          ),
          if (_bankBalances.isNotEmpty) ...[
            const SizedBox(height: 8),
            if (_bankBalances.length == 1)
              _bankBalanceMiniCard(_bankBalances.first)
            else
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    for (var i = 0; i < _bankBalances.length; i++) ...[
                      if (i > 0) const SizedBox(width: 8),
                      SizedBox(
                        width: 210,
                        child: _bankBalanceMiniCard(_bankBalances[i]),
                      ),
                    ],
                  ],
                ),
              ),
          ],
        ],
      ),
    );
  }

  void _openBankDetail(Rec b) {
    final from = _month.millisecondsSinceEpoch;
    final to = DateTime(_month.year, _month.month + 1).millisecondsSinceEpoch;
    Navigator.of(context)
        .push(
          MaterialPageRoute<void>(
            builder: (_) => _BankDetailScreen(
              balance: b,
              monthLabel: DateFormat('MMM yyyy').format(_month),
              fromMs: from,
              toMs: to,
              onTag: _tag,
              onImportPdf: _importPdf,
            ),
          ),
        )
        .then((_) => _load());
  }

  Widget _bankBalanceMiniCard(Rec b) {
    final scheme = Theme.of(context).colorScheme;
    final name = b['bank_name'] as String;
    final opening = ((b['opening'] as num?) ?? 0).toDouble();
    final closing = ((b['closing'] as num?) ?? 0).toDouble();
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: () => _openBankDetail(b),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.14),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.account_balance_rounded,
                      size: 14, color: scheme.onPrimary.withValues(alpha: 0.9)),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                        color: scheme.onPrimary,
                      ),
                    ),
                  ),
                  Icon(Icons.chevron_right_rounded,
                      size: 16, color: scheme.onPrimary.withValues(alpha: 0.8)),
                ],
              ),
              const SizedBox(height: 2),
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(
                  'Open ${_money.format(opening)} → Close ${_money.format(closing)}',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w500,
                    color: scheme.onPrimary.withValues(alpha: 0.88),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _totalChip(String label, double v, IconData icon) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(5),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.22),
              shape: BoxShape.circle,
            ),
            child: Icon(icon, size: 12, color: scheme.onPrimary),
          ),
          const SizedBox(width: 7),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label,
                    style: TextStyle(
                        fontSize: 11,
                        color: scheme.onPrimary.withValues(alpha: 0.8))),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(_money.format(v),
                      style: TextStyle(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w700,
                          color: scheme.onPrimary)),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _remarkCard(Rec r) {
    final scheme = Theme.of(context).colorScheme;
    final remark = r['remark'] as String;
    final stores = _stores[remark] ?? const <Rec>[];
    final total = ((r['total'] as num?) ?? 0).toDouble();
    final share = _spentTotal > 0 ? (total / _spentTotal).clamp(0.0, 1.0) : 0.0;
    return Card(
      elevation: 0,
      margin: const EdgeInsets.only(bottom: 10),
      color: scheme.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.5)),
      ),
      clipBehavior: Clip.antiAlias,
      child: ExpansionTile(
        shape: const Border(),
        collapsedShape: const Border(),
        tilePadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
        leading: CircleAvatar(
          backgroundColor: scheme.primaryContainer,
          foregroundColor: scheme.onPrimaryContainer,
          child: Icon(_remarkIcon(remark), size: 20),
        ),
        title: Row(
          children: [
            Expanded(
              child: Text(_cap(remark),
                  style: const TextStyle(fontWeight: FontWeight.w600)),
            ),
            Text(_amount(r['total']),
                style: TextStyle(
                    fontWeight: FontWeight.w800, fontSize: 15, color: _red)),
          ],
        ),
        subtitle: Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Text(
              '${r['cnt']} payments · ${stores.length} ${stores.length == 1 ? 'place' : 'places'} · ${(share * 100).toStringAsFixed(0)}%',
              style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant)),
        ),
        children: [
          for (final s in stores)
            ListTile(
              dense: true,
              contentPadding: const EdgeInsets.fromLTRB(22, 0, 18, 0),
              leading: Icon(Icons.storefront_outlined,
                  size: 18, color: scheme.onSurfaceVariant),
              title: Text(s['party'] as String,
                  maxLines: 1, overflow: TextOverflow.ellipsis),
              subtitle: Text('${s['cnt']} payments'),
              trailing: Text(_amount(s['total']),
                  style: const TextStyle(fontWeight: FontWeight.w600)),
              onTap: () => _tag(s['party'] as String, initial: remark),
            ),
          const SizedBox(height: 6),
        ],
      ),
    );
  }

  Widget _recvCard(Rec r) {
    final scheme = Theme.of(context).colorScheme;
    final name = r['name'] as String;
    final parties = ((r['parties'] as String?) ?? '').split(',');
    final showParties = parties.length > 1 || parties.first != name;
    return Card(
      elevation: 0,
      margin: const EdgeInsets.only(bottom: 10),
      color: scheme.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.5)),
      ),
      clipBehavior: Clip.antiAlias,
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
        leading: CircleAvatar(
          backgroundColor: _green.withValues(alpha: 0.12),
          foregroundColor: _green,
          child: Text(_initial(name),
              style: const TextStyle(fontWeight: FontWeight.w700)),
        ),
        title: Text(_cap(name),
            style: const TextStyle(fontWeight: FontWeight.w600)),
        subtitle: Text(
            '${r['cnt']} times${showParties ? ' · ${parties.join(', ')}' : ''}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis),
        trailing: Text(_amount(r['total']),
            style: TextStyle(
                fontSize: 15, fontWeight: FontWeight.w800, color: _green)),
        onTap: parties.length == 1
            ? () => _tag(parties.first,
                initial: parties.first != name ? name : null)
            : null,
      ),
    );
  }

  Widget _empty(String t) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 12),
        child: Text(t, style: TextStyle(color: Theme.of(context).hintColor)),
      );

  Widget _emptyCenter(String t, IconData icon) => Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 48, color: Theme.of(context).hintColor),
            const SizedBox(height: 12),
            Text(t, style: TextStyle(color: Theme.of(context).hintColor)),
          ],
        ),
      );
}

class _BankDetailScreen extends StatefulWidget {
  const _BankDetailScreen({
    required this.balance,
    required this.monthLabel,
    required this.fromMs,
    required this.toMs,
    required this.onTag,
    required this.onImportPdf,
  });

  final Rec balance;
  final String monthLabel;
  final int fromMs;
  final int toMs;
  final Future<void> Function(String party, {String? initial}) onTag;
  final Future<void> Function() onImportPdf;

  @override
  State<_BankDetailScreen> createState() => _BankDetailScreenState();
}

class _BankDetailScreenState extends State<_BankDetailScreen> {
  List<Rec> _txns = [];
  bool _loading = true;
  int _section = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final key = widget.balance['account_key'] as String;
    final rows = await DB.byAccount(key, widget.fromMs, widget.toMs);
    if (!mounted) return;
    setState(() {
      _txns = rows;
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final bankName = widget.balance['bank_name'] as String;
    final opening = ((widget.balance['opening'] as num?) ?? 0).toDouble();
    final closing = ((widget.balance['closing'] as num?) ?? 0).toDouble();
    final netChange = closing - opening;

    var spent = 0.0;
    var received = 0.0;
    final spentTxns = <Rec>[];
    final recvTxns = <Rec>[];
    for (final t in _txns) {
      final type = t['type'] as String;
      final amt = ((t['amount'] as num?) ?? 0).toDouble();
      if (type == 'debit') {
        spent += amt;
        spentTxns.add(t);
      } else if (type == 'credit') {
        received += amt;
        recvTxns.add(t);
      }
    }
    final activeTxns = _section == 0 ? spentTxns : recvTxns;

    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(bankName,
                style:
                    const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
            Text(widget.monthLabel,
                style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
          ],
        ),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : GestureDetector(
              onHorizontalDragEnd: (d) {
                final v = d.primaryVelocity ?? 0;
                if (v < -250 && _section == 0) {
                  setState(() => _section = 1);
                } else if (v > 250 && _section == 1) {
                  setState(() => _section = 0);
                }
              },
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
                children: [
                  Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(20),
                      gradient: LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [scheme.primary, scheme.tertiary],
                      ),
                    ),
                    child: Column(
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: _statBox(
                                'Opening',
                                _money.format(opening),
                                scheme.onPrimary,
                              ),
                            ),
                            Expanded(
                              child: _statBox(
                                'Closing',
                                _money.format(closing),
                                scheme.onPrimary,
                              ),
                            ),
                            Expanded(
                              child: _statBox(
                                'Net',
                                '${netChange >= 0 ? '+' : '-'}${_money.format(netChange.abs())}',
                                scheme.onPrimary,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 12, vertical: 10),
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.14),
                            borderRadius: BorderRadius.circular(14),
                          ),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text(
                                'Spent ${_money.format(spent)}',
                                style: TextStyle(
                                  color: scheme.onPrimary,
                                  fontWeight: FontWeight.w600,
                                  fontSize: 12.5,
                                ),
                              ),
                              Text(
                                'Received ${_money.format(received)}',
                                style: TextStyle(
                                  color: scheme.onPrimary,
                                  fontWeight: FontWeight.w600,
                                  fontSize: 12.5,
                                ),
                              ),
                              Text(
                                '${_txns.length} txns',
                                style: TextStyle(
                                  color:
                                      scheme.onPrimary.withValues(alpha: 0.85),
                                  fontSize: 12.5,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),
                  Container(
                    padding: const EdgeInsets.all(4),
                    decoration: BoxDecoration(
                      color:
                          scheme.surfaceContainerHighest.withValues(alpha: 0.6),
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Row(
                      children: [
                        _detailPill(
                          index: 0,
                          label: 'Spent (${spentTxns.length})',
                          icon: Icons.arrow_upward_rounded,
                          activeColor: _red,
                        ),
                        _detailPill(
                          index: 1,
                          label: 'Received (${recvTxns.length})',
                          icon: Icons.arrow_downward_rounded,
                          activeColor: _green,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  if (_txns.isEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 32),
                      child: Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              'Existing transactions were imported before per-bank tracking. Select this bank\'s PDF once to link them.',
                              textAlign: TextAlign.center,
                              style:
                                  TextStyle(color: Theme.of(context).hintColor),
                            ),
                            const SizedBox(height: 14),
                            FilledButton.tonalIcon(
                              onPressed: () async {
                                await widget.onImportPdf();
                                await _load();
                              },
                              icon: const Icon(Icons.picture_as_pdf_outlined,
                                  size: 18),
                              label: const Text('Select PDF to link'),
                            ),
                          ],
                        ),
                      ),
                    )
                  else if (activeTxns.isEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 32),
                      child: Center(
                        child: Text(
                          _section == 0
                              ? 'No spent transactions for this bank'
                              : 'No received transactions for this bank',
                          style: TextStyle(color: Theme.of(context).hintColor),
                        ),
                      ),
                    ),
                  for (final t in activeTxns) _txnTile(t),
                ],
              ),
            ),
    );
  }

  Widget _detailPill({
    required int index,
    required String label,
    required IconData icon,
    required Color activeColor,
  }) {
    final scheme = Theme.of(context).colorScheme;
    final selected = _section == index;
    return Expanded(
      child: GestureDetector(
        onTap: () => setState(() => _section = index),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOutCubic,
          padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 10),
          decoration: BoxDecoration(
            color: selected ? scheme.surface : Colors.transparent,
            borderRadius: BorderRadius.circular(12),
            boxShadow: selected
                ? [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.06),
                      blurRadius: 6,
                      offset: const Offset(0, 2),
                    ),
                  ]
                : null,
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon,
                  size: 16,
                  color: selected ? activeColor : scheme.onSurfaceVariant),
              const SizedBox(width: 6),
              Text(
                label,
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  color: selected ? scheme.onSurface : scheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _statBox(String label, String value, Color fg) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label,
              style:
                  TextStyle(fontSize: 11.5, color: fg.withValues(alpha: 0.8))),
          const SizedBox(height: 2),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(value,
                style: TextStyle(
                    fontSize: 17, fontWeight: FontWeight.w800, color: fg)),
          ),
        ],
      );

  Widget _txnTile(Rec t) {
    final scheme = Theme.of(context).colorScheme;
    final type = t['type'] as String;
    final isSelf = type == 'self';
    final debit = type == 'debit';
    final color = isSelf ? scheme.primary : (debit ? _red : _green);
    final remark = t['remark'] as String?;
    final date = DateTime.fromMillisecondsSinceEpoch(t['date'] as int);
    final dateLabel = (date.hour == 0 && date.minute == 0)
        ? DateFormat('d MMM yyyy').format(date)
        : DateFormat('d MMM, h:mm a').format(date);

    return Card(
      elevation: 0,
      margin: const EdgeInsets.only(bottom: 8),
      color: scheme.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.4)),
      ),
      clipBehavior: Clip.antiAlias,
      child: ListTile(
        onTap: isSelf
            ? null
            : () async {
                await widget.onTag(t['party'] as String, initial: remark);
                await _load();
              },
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
        leading: CircleAvatar(
          backgroundColor: color.withValues(alpha: 0.12),
          child: Icon(
            isSelf
                ? Icons.swap_horiz_rounded
                : remark != null
                    ? _remarkIcon(remark)
                    : (debit ? Icons.arrow_upward : Icons.arrow_downward),
            color: color,
            size: 20,
          ),
        ),
        title: Text(
          isSelf
              ? 'Self Transfer'
              : (remark != null ? _cap(remark) : t['party'] as String),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontWeight: FontWeight.w600),
        ),
        subtitle: Text('${t['party']} · $dateLabel',
            maxLines: 1, overflow: TextOverflow.ellipsis),
        trailing: Text(
          '${isSelf ? '' : (debit ? '-' : '+')}${_amount(t['amount'])}',
          style: TextStyle(
              fontSize: 15, fontWeight: FontWeight.w700, color: color),
        ),
      ),
    );
  }
}
