import 'dart:async';

import 'package:flutter/material.dart';
import 'package:home_widget/home_widget.dart';
import 'package:intl/intl.dart';
import 'package:quick_actions/quick_actions.dart';

import 'accounts.dart';
import 'accounts_screen.dart';
import 'app_lock_service.dart';
import 'app_theme.dart';
import 'cloud_status.dart';
import 'dashboard_widgets.dart';
import 'db.dart';
import 'firebase_session.dart';
import 'future_payments.dart';
import 'future_payments_screen.dart';
import 'home_guide.dart';
import 'login_screen.dart';
import 'messages.dart';
import 'month_report.dart';
import 'pdf_importer.dart';
import 'reports_screen.dart';
import 'settings_screen.dart';
import 'sms_parser.dart';
import 'sync.dart';
import 'supabase_backup.dart';
import 'widget_sync.dart';

const _quick = ['tea', 'food', 'petrol', 'grocery', 'recharge', 'mom', 'dad'];

String _cap(String s) {
  if (s.isEmpty || s.contains('@')) return s;
  return s[0].toUpperCase() + s.substring(1);
}

String _amount(Object? v) => CurrencyDisplay.format((v as num?) ?? 0);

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

enum _AccountAction { monthReport, settings, signOut, skipGuide }

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key, this.futurePaymentsOwner});

  @visibleForTesting
  final String? futurePaymentsOwner;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> with WidgetsBindingObserver {
  DateTime _month = DateTime(DateTime.now().year, DateTime.now().month);
  bool _loading = true;
  String _filter = 'all'; // 'all', 'debit', 'credit', 'untagged'
  Set<String> _categoryFilter = {};
  String? _accountFilter;
  DateTimeRange? _range;
  String _query = '';
  bool _searchOpen = false;
  bool _hideSummary = false;
  bool _loadFailed = false;
  bool _inboxAvailable = false;
  int _loadRequest = 0;
  int _tab = 0;
  int _version = 0;
  List<FinanceAccount> _accounts = [];
  List<Rec> _rangeRows = [];
  final _scrollCtrl = ScrollController();
  final _txnsKey = GlobalKey();
  final _futurePaymentsKey = GlobalKey<FuturePaymentsScreenState>();
  StreamSubscription<Uri?>? _widgetClickSub;
  bool _addDialogOpen = false;
  bool _selectingEntries = false;
  bool _deletingEntries = false;
  final _selectedEntries = <String>{};
  bool _shortcutsReady = false;
  bool _openedFromShortcut = false;
  bool _guideChecked = false;
  bool _guideOpen = false;
  final _guideAnchors = {
    for (final target in HomeGuideTarget.values) target: GlobalKey(),
  };

  double _spentTotal = 0;
  double _recvTotal = 0;
  List<Rec> _all = [];
  List<Rec> _bankBalances = [];
  List<FuturePayment> _futurePayments = [];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    AppLockService.locked.addListener(_onAppLockChanged);
    SupabaseBackup.restoredData.addListener(_reloadRestoredData);
    _load().then((_) {
      if (!mounted) return;
      unawaited(updateHomeWidget());
      unawaited(_maybeShowGuide());
    });
    SupabaseBackup.start();
    unawaited(_loadFuturePayments());
    unawaited(_initShortcuts().whenComplete(() {
      _shortcutsReady = true;
      unawaited(_maybeShowGuide());
    }));
    isLiteFlavor().then((lite) {
      if (mounted) setState(() => _inboxAvailable = !lite);
    }).catchError((Object _) {});
  }

  void _reloadRestoredData() {
    unawaited(_load().then((_) => updateHomeWidget()));
    unawaited(_loadFuturePayments());
  }

  void _showSnack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          content: Text(message),
        ),
      );
  }

  DateTime? _reportReadyMonth() {
    final now = DateTime.now();
    final daysInMonth = DateTime(now.year, now.month + 1, 0).day;
    if (now.day >= daysInMonth - 2) {
      return DateTime(now.year, now.month);
    }
    if (now.day <= 3) {
      return DateTime(now.year, now.month - 1);
    }
    return null;
  }

  Future<void> _openMonthReport(DateTime targetMonth) async {
    final from =
        DateTime(targetMonth.year, targetMonth.month).millisecondsSinceEpoch;
    final to = DateTime(targetMonth.year, targetMonth.month + 1)
        .millisecondsSinceEpoch;
    final txns = await DB.all(from, to);
    if (!mounted) return;
    if (txns.isEmpty) {
      _showSnack(
        AppMessages.reportEmptyMonth(
          DateFormat('MMMM yyyy').format(targetMonth),
        ),
      );
      return;
    }
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => MonthReportScreen(month: targetMonth),
      ),
    );
  }

  Future<void> _signOut() async {
    await FirebaseSession.signOut();
    if (!mounted) return;
    Navigator.of(context).pushAndRemoveUntil(
      MaterialPageRoute(builder: (_) => const LoginScreen()),
      (_) => false,
    );
  }

  Future<void> _loadFuturePayments() async {
    final owner = widget.futurePaymentsOwner ?? FirebaseSession.uid;
    if (owner == null) return;
    try {
      final payments = await FuturePayments.list(owner);
      if (!mounted ||
          (widget.futurePaymentsOwner ?? FirebaseSession.uid) != owner) {
        return;
      }
      setState(() => _futurePayments = payments);
      if (await FuturePayments.notificationsEnabled()) {
        await FuturePayments.schedule(owner, payments);
      }
    } catch (error) {
      debugPrint('Couldn’t load future payments: $error');
    }
  }

  void _openFuturePayments() => setState(() => _tab = 1);

  void _openAccounts() {
    Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => AccountsScreen(
          onChanged: _load,
          onAdd: (id) => _addManual(account: id),
          onImport: (id) => _importPdf(account: id),
        ),
      ),
    );
  }

  @override
  void dispose() {
    SupabaseBackup.restoredData.removeListener(_reloadRestoredData);
    WidgetsBinding.instance.removeObserver(this);
    AppLockService.locked.removeListener(_onAppLockChanged);
    _widgetClickSub?.cancel();
    _scrollCtrl.dispose();
    super.dispose();
  }

  void _onAppLockChanged() {
    if (!AppLockService.locked.value) unawaited(_maybeShowGuide());
  }

  bool get _canOpenGuide =>
      mounted &&
      !AppLockService.locked.value &&
      ModalRoute.of(context)?.isCurrent == true;

  Future<void> _maybeShowGuide({bool replay = false}) async {
    if (_guideOpen || !_canOpenGuide) return;
    if (!replay &&
        (_guideChecked ||
            _loading ||
            !_shortcutsReady ||
            _openedFromShortcut)) {
      return;
    }
    final owner = FirebaseSession.uid;
    if (owner == null) return;
    _guideOpen = true;
    try {
      if (!replay && await HomeGuideProgress.hasSeen(owner)) {
        _guideChecked = true;
        return;
      }
      await WidgetsBinding.instance.endOfFrame;
      if (!_canOpenGuide || FirebaseSession.uid != owner) return;
      if (!replay && (_loading || _openedFromShortcut)) return;

      if (_scrollCtrl.hasClients && _scrollCtrl.offset != 0) {
        _scrollCtrl.jumpTo(0);
        await WidgetsBinding.instance.endOfFrame;
        if (!_canOpenGuide || FirebaseSession.uid != owner) return;
      }
      final name = FirebaseSession.currentUser?.displayName?.trim();
      if (!mounted) return;
      _guideChecked = true;
      var outcome = await showHomeGuide(
        context,
        name: name == null || name.isEmpty ? null : name,
        anchors: _guideAnchors,
      );
      if (outcome == HomeGuideOutcome.completed) {
        outcome = await _guideAccountAndSettings(owner);
      }
      if (outcome != null && mounted && FirebaseSession.uid == owner) {
        await HomeGuideProgress.markSeen(owner);
      }
    } catch (error) {
      debugPrint('Couldn’t open the home guide: $error');
    } finally {
      _guideOpen = false;
    }
  }

  Future<HomeGuideOutcome?> _guideAccountAndSettings(String owner) async {
    if (!_canOpenGuide || FirebaseSession.uid != owner) return null;
    final action = await _openAccountMenu(guiding: true);
    if (action == _AccountAction.skipGuide) return HomeGuideOutcome.skipped;
    if (action != _AccountAction.settings ||
        !mounted ||
        !_canOpenGuide ||
        FirebaseSession.uid != owner) {
      return null;
    }
    return Navigator.of(context).push<HomeGuideOutcome>(
      MaterialPageRoute(
        builder: (_) => SettingsScreen(selectedMonth: _month, guided: true),
      ),
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) {
      unawaited(updateHomeWidget());
    } else if (state == AppLifecycleState.resumed) {
      _load();
      SupabaseBackup.start();
      unawaited(_loadFuturePayments());
    }
  }

  Future<void> _initShortcuts() async {
    _widgetClickSub = HomeWidget.widgetClicked.listen(_handleWidgetUri);

    try {
      final initialUri = await HomeWidget.initiallyLaunchedFromHomeWidget();
      if (initialUri != null && mounted) {
        if (initialUri.scheme == 'spendtracker') _openedFromShortcut = true;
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
    _openedFromShortcut = true;
    if (uri.host == 'add') {
      final type = uri.queryParameters['type'] == 'credit' ? 'credit' : 'debit';
      setState(() => _tab = 0);
      _addManual(initialType: type);
    } else if (uri.host == 'untagged') {
      setState(() {
        _filter = 'untagged';
        _tab = 0;
        _categoryFilter = {};
        _accountFilter = null;
        _range = null;
        _rangeRows = _all;
        _query = '';
        _searchOpen = false;
      });
      _scrollToTransactions();
    }
  }

  Future<String?> _askPdfPassword({
    bool wrongPassword = false,
    int wrongAttempts = 0,
  }) {
    final c = TextEditingController();
    var obscure = true;
    String? inlineError = wrongPassword
        ? (wrongAttempts >= 3
            ? AppMessages.pdfTooManyAttempts
            : AppMessages.pdfWrongPassword)
        : null;
    AppLockService.skipNextLock = true;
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
                onSubmitted: (v) {
                  final trimmed = v.trim();
                  if (trimmed.isEmpty) {
                    setDialogState(
                        () => inlineError = AppMessages.pdfNeedsPassword);
                    return;
                  }
                  Navigator.pop(dialogCtx, trimmed);
                },
              ),
              if (inlineError != null) ...[
                const SizedBox(height: 8),
                Text(
                  inlineError!,
                  style: TextStyle(
                    color: Theme.of(ctx).colorScheme.error,
                    fontSize: 12.5,
                  ),
                ),
              ],
            ],
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(dialogCtx),
                child: const Text('Cancel')),
            if (wrongAttempts < 3)
              FilledButton(
                  onPressed: () {
                    final trimmed = c.text.trim();
                    if (trimmed.isEmpty) {
                      setDialogState(
                          () => inlineError = AppMessages.pdfNeedsPassword);
                      return;
                    }
                    Navigator.pop(dialogCtx, trimmed);
                  },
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
      _showSnack(AppMessages.smsNotFound);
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

  Future<void> _importPdf({String? account}) async {
    var progressOpen = false;
    void setParsingDialog(bool open) {
      if (!mounted) return;
      if (open && !progressOpen) {
        progressOpen = true;
        showDialog<void>(
          context: context,
          barrierDismissible: false,
          builder: (_) => PopScope(
            canPop: false,
            child: AlertDialog(
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(24)),
              content: const Row(
                children: [
                  SizedBox(
                    width: 24,
                    height: 24,
                    child: CircularProgressIndicator(strokeWidth: 2.5),
                  ),
                  SizedBox(width: 16),
                  Expanded(child: Text(AppMessages.pdfParsing)),
                ],
              ),
            ),
          ),
        );
      } else if (!open && progressOpen) {
        progressOpen = false;
        Navigator.of(context, rootNavigator: true).pop();
      }
    }

    try {
      final res = await importStatementPdf(
        askPassword: _askPdfPassword,
        financeAccountId: account,
        onParsingStateChanged: setParsingDialog,
      );
      setParsingDialog(false);
      if (!mounted || res.cancelled) return;

      if (res.parsed == 0) {
        _showSnack(AppMessages.pdfUnsupported);
        return;
      }

      if (res.latestDateMs != null) {
        final dt = DateTime.fromMillisecondsSinceEpoch(res.latestDateMs!);
        _month = DateTime(dt.year, dt.month);
        _range = null;
      }
      await _load();
      if (!mounted) return;
      if (res.isAllDuplicates) {
        await showDialog<void>(
          context: context,
          builder: (ctx) => AlertDialog(
            icon: Icon(Icons.warning_amber_rounded,
                color: FinanceColors.of(ctx).warning, size: 32),
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
            title: const Text('Duplicate PDF detected'),
            content: Text(
              'All ${res.skippedDuplicates} transactions from this statement are already imported.',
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
      _showSnack(
          parts.isNotEmpty ? parts.join(', ') : AppMessages.pdfUnsupported);
    } on PdfImportException catch (e) {
      setParsingDialog(false);
      _showSnack(e.message);
    } catch (_) {
      setParsingDialog(false);
      _showSnack(AppMessages.pdfCorrupted);
    } finally {
      setParsingDialog(false);
    }
  }

  Future<void> _load() async {
    final request = ++_loadRequest;
    final from = _month.millisecondsSinceEpoch;
    final to = DateTime(_month.year, _month.month + 1).millisecondsSinceEpoch;
    final range = _range;
    try {
      final results = await Future.wait([
        DB.all(from, to),
        DB.bankBalances(from),
        FinanceAccounts.list(),
        if (range != null)
          DB.all(
              range.start.millisecondsSinceEpoch,
              DateTime(range.end.year, range.end.month, range.end.day + 1)
                  .millisecondsSinceEpoch),
      ]);
      if (!mounted || request != _loadRequest) return;
      final rows = results[0] as List<Rec>;
      var spent = 0.0;
      var received = 0.0;
      for (final row in rows) {
        if (row['type'] == 'debit') spent += row['amount'] as num;
        if (row['type'] == 'credit') received += row['amount'] as num;
      }
      setState(() {
        _spentTotal = spent;
        _recvTotal = received;
        _all = rows;
        _rangeRows = range == null ? rows : results[3] as List<Rec>;
        _bankBalances = results[1] as List<Rec>;
        _accounts = results[2] as List<FinanceAccount>;
        _selectedEntries
            .retainAll(_rangeRows.map((row) => row['ref'] as String));
        _loading = false;
        _loadFailed = false;
        _version++;
      });
    } catch (_) {
      if (!mounted || request != _loadRequest) return;
      setState(() {
        _loading = false;
        _loadFailed = true;
      });
    }
  }

  void _shift(int direction) {
    setState(() {
      _month = DateTime(_month.year, _month.month + direction);
      _range = null;
      _loading = true;
    });
    unawaited(_load());
  }

  // ---------- dialogs ----------

  Future<String?> _askRemark(String title, {String? initial}) {
    final c = TextEditingController(text: initial ?? '');
    return showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        scrollable: true,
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

  Future<void> _addManual(
      {String initialType = 'debit', String? account, Rec? existing}) async {
    if (_addDialogOpen) return;
    _addDialogOpen = true;
    final amt = TextEditingController(text: existing?['amount']?.toString());
    final rem = TextEditingController(text: existing?['remark']?.toString());
    var type = existing?['type'] as String? ?? initialType;
    final oldParty = existing?['party'] as String?;
    final imported =
        oldParty != null && oldParty != 'cash' && oldParty != 'online';
    var paymentType =
        oldParty == null || oldParty == 'cash' ? 'cash' : 'online';
    final today = DateUtils.dateOnly(DateTime.now());
    final originalDate = existing == null
        ? null
        : DateTime.fromMillisecondsSinceEpoch(existing['date'] as int);
    var entryDate = DateUtils.dateOnly(originalDate ?? today);
    var accountId = existing?['finance_account_id'] as String? ?? account;
    final choices =
        _accounts.where((a) => !a.archived || a.id == accountId).toList();
    if (!choices.any((a) => a.id == accountId)) accountId = null;
    String? inlineError;
    final ok = await showDialog<Object>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          scrollable: true,
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
          title:
              Text(existing == null ? 'Add transaction' : 'Edit transaction'),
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
                onChanged: (_) {
                  if (inlineError != null) setS(() => inlineError = null);
                },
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
                onChanged: (_) {
                  if (inlineError != null) setS(() => inlineError = null);
                },
                decoration: InputDecoration(
                  labelText: 'Remark (tea, cash from mom...)',
                  filled: true,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide: BorderSide.none,
                  ),
                ),
              ),
              const SizedBox(height: 12),
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Date'),
                subtitle: Text(DateUtils.isSameDay(entryDate, today)
                    ? 'Today'
                    : DateFormat.yMMMd().format(entryDate)),
                trailing: const Icon(Icons.calendar_today_outlined),
                onTap: () async {
                  FocusScope.of(ctx).unfocus();
                  final picked = await showDatePicker(
                    context: ctx,
                    initialDate: entryDate,
                    firstDate: DateTime(1900),
                    lastDate: entryDate.isAfter(today) ? entryDate : today,
                    helpText: 'Entry date',
                  );
                  if (picked != null && ctx.mounted) {
                    setS(() => entryDate = picked);
                  }
                },
              ),
              const SizedBox(height: 12),
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'Payment type',
                    style: Theme.of(ctx).textTheme.bodySmall,
                  ),
                  const SizedBox(height: 4),
                  SegmentedButton<String>(
                    expandedInsets: EdgeInsets.zero,
                    showSelectedIcon: false,
                    segments: const [
                      ButtonSegment(
                        value: 'cash',
                        label: Text('Cash'),
                        icon: Icon(Icons.payments_outlined, size: 16),
                      ),
                      ButtonSegment(
                        value: 'online',
                        label: Text('Online'),
                        icon: Icon(Icons.qr_code_rounded, size: 16),
                      ),
                    ],
                    selected: {paymentType},
                    onSelectionChanged: (selection) {
                      FocusScope.of(ctx).unfocus();
                      setS(() => paymentType = selection.single);
                    },
                  ),
                ],
              ),
              if (choices.isNotEmpty) ...[
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  initialValue: accountId,
                  isExpanded: true,
                  decoration:
                      const InputDecoration(labelText: 'Account (optional)'),
                  items: [
                    const DropdownMenuItem(
                        value: null, child: Text('No account')),
                    for (final a in choices)
                      DropdownMenuItem(
                          value: a.id,
                          child: Text(a.name, overflow: TextOverflow.ellipsis)),
                  ],
                  onChanged: (value) => setS(() => accountId = value),
                ),
              ],
              if (inlineError != null) ...[
                const SizedBox(height: 10),
                Text(
                  inlineError!,
                  style: TextStyle(
                    color: Theme.of(ctx).colorScheme.error,
                    fontSize: 12.5,
                  ),
                ),
              ],
            ],
          ),
          actions: [
            if (existing != null &&
                _accounts.where((a) => !a.archived).length >= 2)
              TextButton(
                  onPressed: () => Navigator.pop(ctx, 'transfer'),
                  child: const Text('Record as transfer')),
            if (imported)
              TextButton(
                  onPressed: () => Navigator.pop(ctx, 'tag'),
                  child: const Text('Tag payee')),
            TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Cancel')),
            FilledButton(
                onPressed: () {
                  final a = double.tryParse(amt.text.trim());
                  if (a == null || !a.isFinite || a <= 0) {
                    setS(() => inlineError = AppMessages.enterValidAmount);
                    return;
                  }
                  if (existing == null && rem.text.trim().isEmpty) {
                    setS(() => inlineError = AppMessages.enterRemark);
                    return;
                  }
                  Navigator.pop(ctx, true);
                },
                child: Text(existing == null ? 'Add' : 'Save')),
          ],
        ),
      ),
    );
    final a = double.tryParse(amt.text.trim());
    final remark = rem.text;
    // The dialog keeps its field state through the closing transition.
    unawaited(Future<void>.delayed(const Duration(milliseconds: 350), () {
      amt.dispose();
      rem.dispose();
    }));
    _addDialogOpen = false;
    if (ok == 'transfer' && mounted) {
      if (await showTransferEditor(context, _accounts, existing: existing) &&
          mounted) {
        await _load();
      }
      return;
    }
    if (ok == 'tag' && imported && mounted) {
      await _tag(oldParty, initial: existing?['remark'] as String?);
      return;
    }
    if (ok != true || a == null || !mounted) return;
    final date = DateUtils.isSameDay(entryDate, originalDate)
        ? originalDate
        : DateUtils.isSameDay(entryDate, today)
            ? DateTime.now()
            : entryDate;
    try {
      if (existing == null) {
        await DB.addManual(a, type, remark,
            party: paymentType, date: date, financeAccountId: accountId);
      } else {
        await DB.editTransaction(existing['ref'] as String,
            amount: a,
            type: type,
            remark: remark,
            party: imported ? oldParty : paymentType,
            date: date!,
            financeAccountId: accountId);
      }
    } catch (_) {
      _showSnack('Could not save the transaction');
      return;
    }
    if (!mounted) return;
    if (_month.year != entryDate.year || _month.month != entryDate.month) {
      setState(() => _month = DateTime(entryDate.year, entryDate.month));
    }
    await _load();
  }

  void _toggleEntry(String ref) {
    if (_deletingEntries) return;
    setState(() {
      _selectingEntries = true;
      if (!_selectedEntries.add(ref)) _selectedEntries.remove(ref);
    });
  }

  void _stopSelectingEntries() {
    if (_deletingEntries) return;
    setState(() {
      _selectingEntries = false;
      _selectedEntries.clear();
    });
  }

  Future<void> _confirmDeleteEntries([List<String>? entries]) async {
    if (_deletingEntries) return;
    final refs = entries ?? _selectedEntries.toList();
    if (refs.isEmpty) return;
    final count = refs.length;
    final colors = Theme.of(context).colorScheme;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        icon: Icon(Icons.delete_outline_rounded, color: colors.error),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
        title:
            Text(count == 1 ? 'Delete this entry?' : 'Delete $count entries?'),
        content: const Text(
            'The selected entries will also be removed from your synced data.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel')),
          FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: colors.error,
                foregroundColor: colors.onError,
              ),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Delete')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _deletingEntries = true);
    try {
      await DB.deleteEntries(refs);
      await _load();
      if (!mounted) return;
      setState(() {
        _selectingEntries = false;
        _selectedEntries.clear();
      });
    } catch (_) {
      _showSnack('Could not delete the selected entries. Try again.');
    } finally {
      if (mounted) setState(() => _deletingEntries = false);
    }
  }

  // ---------- build ----------

  Future<_AccountAction?> _openAccountMenu({bool guiding = false}) {
    final user = FirebaseSession.currentUser;
    final name = user?.displayName?.trim();
    final contacts = [
      user?.email,
      user?.phoneNumber,
    ].whereType<String>().where((contact) => contact.isNotEmpty);

    return showModalBottomSheet<_AccountAction>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      showDragHandle: !guiding,
      isDismissible: !guiding,
      enableDrag: !guiding,
      builder: (sheetContext) {
        final theme = Theme.of(sheetContext);
        final scheme = theme.colorScheme;
        return SafeArea(
          top: false,
          child: SingleChildScrollView(
            padding: const EdgeInsets.only(bottom: 8),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        name == null || name.isEmpty ? 'Account' : name,
                        style: theme.textTheme.titleMedium,
                      ),
                      for (final contact in contacts) Text(contact),
                    ],
                  ),
                ),
                const Divider(height: 1),
                if (guiding) ...[
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(20),
                      child: TourBanner(
                        title: 'Account menu guide',
                        icon: Icons.person_outline_rounded,
                        onSkip: () => Navigator.pop(
                          sheetContext,
                          _AccountAction.skipGuide,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 4),
                ],
                ListTile(
                  leading: const Icon(Icons.summarize_outlined),
                  title: const Text('Month report'),
                  subtitle: guiding
                      ? const Text(
                          'View, share, save, or print your monthly PDF.',
                        )
                      : null,
                  onTap: guiding
                      ? null
                      : () => Navigator.pop(
                            sheetContext,
                            _AccountAction.monthReport,
                          ),
                ),
                ListTile(
                  leading: const Icon(Icons.settings_outlined),
                  title: const Text('Settings'),
                  subtitle: guiding
                      ? const Text(
                          'Manage privacy, backups, and reports.',
                        )
                      : null,
                  onTap: () => Navigator.pop(
                    sheetContext,
                    _AccountAction.settings,
                  ),
                ),
                ListTile(
                  leading: Icon(Icons.logout_rounded, color: scheme.error),
                  title: Text(
                    'Sign out',
                    style: TextStyle(color: scheme.error),
                  ),
                  subtitle: guiding
                      ? const Text('Sign out of your account on this phone.')
                      : null,
                  onTap: guiding
                      ? null
                      : () => Navigator.pop(
                            sheetContext,
                            _AccountAction.signOut,
                          ),
                ),
                if (guiding)
                  Align(
                    alignment: AlignmentDirectional.centerEnd,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                      child: FilledButton(
                        onPressed: () => Navigator.pop(
                          sheetContext,
                          _AccountAction.settings,
                        ),
                        child: const Text('Open Settings'),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  Future<void> _showAccountMenu() async {
    final action = await _openAccountMenu();
    if (!mounted || action == null) return;

    switch (action) {
      case _AccountAction.monthReport:
        await _openMonthReport(_month);
      case _AccountAction.settings:
        setState(() => _tab = 3);
      case _AccountAction.signOut:
        await _signOut();
      case _AccountAction.skipGuide:
        break;
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return PopScope(
      canPop: !_selectingEntries && _tab == 0,
      onPopInvokedWithResult: (popped, _) {
        if (popped) return;
        if (_selectingEntries) {
          _stopSelectingEntries();
        } else if (_tab != 0) {
          setState(() => _tab = 0);
        }
      },
      child: Scaffold(
        backgroundColor: Color.alphaBlend(
            scheme.primary.withValues(alpha: .045), scheme.surface),
        appBar: _selectingEntries
            ? _entrySelectionBar()
            : _tab == 0
                ? _header()
                : null,
        body: SafeArea(
            top: false,
            bottom: false,
            child: IndexedStack(index: _tab, children: [
              _dashboard(),
              FuturePaymentsScreen(
                key: _futurePaymentsKey,
                owner: widget.futurePaymentsOwner ?? FirebaseSession.uid,
                embedded: true,
                refreshVersion: SupabaseBackup.restoredData.value,
                onPaymentsChanged: (payments) =>
                    setState(() => _futurePayments = payments),
              ),
              ReportsScreen(
                  month: _month, version: _version, accounts: _accounts),
              SettingsScreen(
                  selectedMonth: _month,
                  onReplay: () {
                    setState(() => _tab = 0);
                    WidgetsBinding.instance.addPostFrameCallback(
                        (_) => _maybeShowGuide(replay: true));
                  },
                  actions: [
                    (Icons.person_outline, 'User profile', _showAccountMenu),
                    (
                      Icons.account_balance_wallet_outlined,
                      'Manage accounts',
                      _openAccounts
                    ),
                    (
                      Icons.label_outline,
                      'Manage categories',
                      _manageCategories
                    ),
                    (
                      Icons.cloud_outlined,
                      'Cloud sync, backup and restore',
                      _showSync
                    ),
                    (
                      Icons.download_outlined,
                      'Import and export',
                      _showDataMenu
                    ),
                    (
                      Icons.notifications_outlined,
                      'Payment reminders',
                      _openFuturePayments
                    ),
                    (Icons.currency_rupee, 'Currency display', _showCurrency),
                    (
                      Icons.info_outline,
                      'About Spend Tracker',
                      () => showAboutDialog(
                          context: context, applicationName: 'Spend Tracker')
                    ),
                    (Icons.logout, 'Log out', _signOut),
                  ]),
            ])),
        bottomNavigationBar: _selectingEntries
            ? null
            : DashboardNavigation(
                index: _tab,
                onSelect: (tab) => setState(() => _tab = tab),
                addTooltip:
                    _tab == 1 ? 'Add future payment' : 'Add transaction',
                onAdd: _tab == 1
                    ? () => _futurePaymentsKey.currentState?.addPayment()
                    : _addManual,
                addKey: _guideAnchors[HomeGuideTarget.manual],
              ),
      ),
    );
  }

  PreferredSizeWidget _header() {
    const foreground = Colors.white;
    const controlTint = Color(0x1FFFFFFF);
    final now = DateTime.now();

    return CurvedGradientAppBar(
      automaticallyImplyLeading: false,
      titleSpacing: 0,
      titleWidget: LayoutBuilder(builder: (context, constraints) {
        final actionWidth = (constraints.maxWidth / 7.5).clamp(36.0, 48.0);
        final arrowWidth = actionWidth * .82;

        Widget action(Widget child, {double? width}) => SizedBox(
              width: width ?? actionWidth,
              height: 48,
              child: child,
            );

        return IconButtonTheme(
          data: IconButtonThemeData(
              style: IconButton.styleFrom(
            foregroundColor: foreground,
            disabledForegroundColor: foreground.withValues(alpha: .42),
            iconSize: 23,
            minimumSize: Size.zero,
            padding: EdgeInsets.zero,
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          )),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Row(children: [
              action(IconButton(
                key: _guideAnchors[HomeGuideTarget.account],
                tooltip: 'Account',
                onPressed: _showAccountMenu,
                icon: const CircleAvatar(
                  radius: 16,
                  backgroundColor: controlTint,
                  child:
                      Icon(Icons.person_outline, size: 22, color: foreground),
                ),
              )),
              Expanded(
                child: Material(
                  key: _guideAnchors[HomeGuideTarget.month],
                  color: controlTint,
                  borderRadius: BorderRadius.circular(24),
                  clipBehavior: Clip.antiAlias,
                  child: Row(children: [
                    action(
                        IconButton(
                          tooltip: 'Previous month',
                          onPressed: () => _shift(-1),
                          icon: const Icon(Icons.chevron_left),
                        ),
                        width: arrowWidth),
                    Expanded(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          DateFormat('MMM yyyy').format(_month),
                          maxLines: 1,
                          style: const TextStyle(
                            color: foreground,
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ),
                    action(
                        IconButton(
                          tooltip: 'Next month',
                          onPressed:
                              _month.isBefore(DateTime(now.year, now.month))
                                  ? () => _shift(1)
                                  : null,
                          icon: const Icon(Icons.chevron_right),
                        ),
                        width: arrowWidth),
                  ]),
                ),
              ),
              action(CloudStatusButton(
                  onPressed: _showSync, foregroundColor: foreground)),
              action(KeyedSubtree(
                key: _guideAnchors[HomeGuideTarget.sms],
                child: PopupMenuButton<int>(
                  key: _guideAnchors[HomeGuideTarget.statement],
                  tooltip: 'Import and export',
                  icon: const Icon(Icons.download_outlined),
                  iconColor: foreground,
                  iconSize: 23,
                  padding: EdgeInsets.zero,
                  onSelected: _dataAction,
                  itemBuilder: (_) => [
                    for (final entry in _dataItems.entries)
                      PopupMenuItem(value: entry.key, child: Text(entry.value)),
                  ],
                ),
              )),
              action(PopupMenuButton<int>(
                tooltip: 'More options',
                icon: const Icon(Icons.more_vert),
                iconColor: foreground,
                iconSize: 23,
                padding: EdgeInsets.zero,
                onSelected: (value) {
                  if (value == 0) {
                    _handleWidgetUri(Uri.parse('spendtracker://untagged'));
                  } else {
                    _load();
                  }
                },
                itemBuilder: (_) => const [
                  PopupMenuItem(value: 0, child: Text('Untagged transactions')),
                  PopupMenuItem(value: 1, child: Text('Refresh dashboard')),
                ],
              )),
            ]),
          ),
        );
      }),
    );
  }

  Map<int, String> get _dataItems => {
        0: 'Import bank statement PDF',
        1: 'Paste bank SMS',
        if (_inboxAvailable) 2: 'Import SMS from inbox',
        3: 'Export month report as PDF',
      };

  Future<void> _showDataMenu() async {
    final choice = await showModalBottomSheet<int>(
        context: context,
        builder: (sheet) => SafeArea(
                child: Column(mainAxisSize: MainAxisSize.min, children: [
              for (final entry in _dataItems.entries)
                ListTile(
                    title: Text(entry.value),
                    onTap: () => Navigator.pop(sheet, entry.key)),
            ])));
    if (choice != null && mounted) await _dataAction(choice);
  }

  Future<void> _dataAction(int action) async {
    switch (action) {
      case 0:
        final active = _accounts.where((a) => !a.archived).toList();
        String? account;
        if (active.isNotEmpty) {
          account = await showDialog<String>(
              context: context,
              builder: (dialog) => SimpleDialog(
                      title: const Text('Import into account'),
                      children: [
                        SimpleDialogOption(
                            onPressed: () => Navigator.pop(dialog, ''),
                            child: const Text('Statement only')),
                        for (final a in active)
                          SimpleDialogOption(
                              onPressed: () => Navigator.pop(dialog, a.id),
                              child: Text(a.name)),
                      ]));
          if (account == null || !mounted) return;
        }
        await _importPdf(account: account == '' ? null : account);
      case 1:
        await _pasteSms();
      case 2:
        try {
          if (!await syncSms()) {
            _showSnack('SMS permission was denied');
            return;
          }
          await _load();
          _showSnack('SMS import finished');
        } catch (_) {
          _showSnack('Could not import messages');
        }
      case 3:
        await _openMonthReport(_month);
    }
  }

  void _showSync() => showCloudStatus(context);

  Future<void> _showCurrency() async {
    final choice = await showDialog<CurrencyDisplay>(
        context: context,
        builder: (dialog) =>
            SimpleDialog(title: const Text('Currency display'), children: [
              for (final option in CurrencyDisplay.values)
                SimpleDialogOption(
                  onPressed: () => Navigator.pop(dialog, option),
                  child: Row(children: [
                    Icon(option == CurrencyDisplay.current
                        ? Icons.radio_button_checked
                        : Icons.radio_button_unchecked),
                    const SizedBox(width: 12),
                    Text('${option.prefix}1,250'),
                  ]),
                ),
            ]));
    if (choice == null || !mounted) return;
    try {
      await choice.save();
      if (mounted) setState(() {});
    } catch (_) {
      _showSnack('Could not save currency display');
    }
  }

  Future<void> _manageCategories() async {
    final categories = await DB.categories();
    if (!mounted) return;
    final selected = await showDialog<String>(
        context: context,
        builder: (dialog) =>
            SimpleDialog(title: const Text('Manage categories'), children: [
              if (categories.isEmpty)
                const Padding(
                    padding: EdgeInsets.all(16),
                    child:
                        Text('Add or tag a transaction to create a category')),
              for (final category in categories)
                SimpleDialogOption(
                    onPressed: () => Navigator.pop(dialog, category),
                    child: Text(categoryLabel(category))),
            ]));
    if (selected == null || !mounted) return;
    final name = await _askRemark('Rename category', initial: selected);
    if (name == null || !mounted) return;
    try {
      await DB.renameCategory(selected, name);
      _categoryFilter = {};
      await _load();
    } catch (_) {
      _showSnack('Could not rename the category');
    }
  }

  AppBar _entrySelectionBar() => AppBar(
        leading: IconButton(
          tooltip: 'Cancel selection',
          onPressed: _deletingEntries ? null : _stopSelectingEntries,
          icon: const Icon(Icons.close),
        ),
        title: Text('${_selectedEntries.length} selected'),
        actions: [
          IconButton(
            tooltip: 'Delete selected entries',
            onPressed: _selectedEntries.isEmpty || _deletingEntries
                ? null
                : () => _confirmDeleteEntries(),
            icon: const Icon(Icons.delete_outline_rounded),
          ),
        ],
      );

  Widget _dashboard() {
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_loadFailed) {
      return Center(
          child: TextButton.icon(
        onPressed: _load,
        icon: const Icon(Icons.refresh),
        label: const Text('Could not load transactions. Retry'),
      ));
    }
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final names = {for (final account in _accounts) account.id: account.name};
    final breakdown = spendingCategories(_all, limit: 5);
    final categoryNames = <String>{
      for (final item in spendingCategories(_all)) ...item.categories,
      for (final item in spendingCategories(_rangeRows)) ...item.categories,
    };
    final categoryColors = resolveCategoryColors(scheme, categoryNames);
    final query = _query.trim().toLowerCase();
    final groups = <DateTime, ({List<Rec> rows, double spent})>{};
    for (final row in _rangeRows) {
      final type = row['type'];
      final category = transactionCategory(row);
      if (_filter == 'untagged' && (category.isNotEmpty || type == 'self')) {
        continue;
      }
      if ((_filter == 'debit' || _filter == 'credit') && type != _filter) {
        continue;
      }
      if (_categoryFilter.isNotEmpty && !_categoryFilter.contains(category)) {
        continue;
      }
      if (_accountFilter != null && !matchesAccount(row, _accountFilter!)) {
        continue;
      }
      if (query.isNotEmpty &&
          !'${row['party']} $category ${transactionAccount(row, names)} ${row['amount']}'
              .toLowerCase()
              .contains(query)) {
        continue;
      }
      final date = DateUtils.dateOnly(
          DateTime.fromMillisecondsSinceEpoch(row['date'] as int));
      final group = groups.putIfAbsent(date, () => (rows: <Rec>[], spent: 0.0));
      group.rows.add(row);
      if (type == 'debit') {
        groups[date] =
            (rows: group.rows, spent: group.spent + (row['amount'] as num));
      }
    }
    final items = <Object>[
      for (final day in groups.entries) ...[
        (day.key, day.value.spent),
        ...day.value.rows
      ],
    ];
    return RefreshIndicator(
        onRefresh: _load,
        child: CustomScrollView(
          controller: _scrollCtrl,
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            SliverPadding(
                padding: const EdgeInsets.fromLTRB(12, 3, 12, 10),
                sliver: SliverList.list(children: [
                  MonthlySummaryCard(
                      spent: _spentTotal,
                      received: _recvTotal,
                      hidden: _hideSummary,
                      onToggle: () =>
                          setState(() => _hideSummary = !_hideSummary)),
                  const SizedBox(height: 10),
                  _upcomingCard(),
                  const SizedBox(height: 10),
                  SpendingBreakdown(
                      categories: breakdown,
                      total: _spentTotal,
                      categoryColors: categoryColors,
                      selected: _categoryFilter,
                      onReport: () => setState(() => _tab = 2),
                      onCategory: (categories) {
                        setState(() {
                          final same =
                              categories.length == _categoryFilter.length &&
                                  categories.every(_categoryFilter.contains);
                          _categoryFilter = same ? {} : categories;
                          _filter = same ? 'all' : 'debit';
                          _range = null;
                          _rangeRows = _all;
                        });
                        _scrollToTransactions();
                      }),
                  if (_bankBalances.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    DashboardPanel(
                        padding: EdgeInsets.zero,
                        child: Column(children: [
                          for (final row in _bankBalances)
                            ListTile(
                                leading: Icon(Icons.account_balance_outlined,
                                    color: scheme.primary),
                                title: Text('Statement · ${row['bank_name']}'),
                                subtitle: Text(
                                    'Closing balance ${dashboardMoney(row['closing'] as num)}'),
                                trailing: const Icon(Icons.chevron_right),
                                onTap: () => _openBankDetail(row)),
                        ])),
                  ],
                  if (_reportReadyMonth() case final DateTime ready
                      when _all.isNotEmpty)
                    Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: TextButton.icon(
                            onPressed: () => _openMonthReport(ready),
                            icon: const Icon(Icons.picture_as_pdf_outlined),
                            label: Text(
                                '${DateFormat.MMMM().format(ready)} PDF report'))),
                ])),
            SliverPadding(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                sliver: DecoratedSliver(
                  decoration: BoxDecoration(
                      color: scheme.surface,
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(color: scheme.outlineVariant)),
                  sliver: SliverMainAxisGroup(slivers: [
                    SliverToBoxAdapter(child: _transactionControls(names)),
                    if (items.isEmpty)
                      const SliverToBoxAdapter(
                          child: Padding(
                              padding: EdgeInsets.fromLTRB(14, 10, 14, 24),
                              child: Text('No transactions match this view')))
                    else
                      SliverPadding(
                          padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
                          sliver: SliverList.builder(
                              itemCount: items.length,
                              itemBuilder: (context, index) {
                                final item = items[index];
                                if (item
                                    case (
                                      final DateTime date,
                                      final double total
                                    )) {
                                  return Padding(
                                      padding: const EdgeInsets.fromLTRB(
                                          7, 10, 7, 5),
                                      child: Row(children: [
                                        Expanded(
                                            child: Text(
                                                DateFormat('EEE, d MMM yyyy')
                                                    .format(date),
                                                style: const TextStyle(
                                                    fontWeight:
                                                        FontWeight.w600))),
                                        const SizedBox(width: 8),
                                        ConstrainedBox(
                                            constraints: const BoxConstraints(
                                                maxWidth: 132),
                                            child: Text(
                                                '${dashboardMoney(total)} spent',
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                textAlign: TextAlign.end,
                                                style:
                                                    theme.textTheme.bodySmall)),
                                      ]));
                                }
                                return _transactionRow(
                                    item as Rec, names, categoryColors);
                              })),
                  ]),
                )),
          ],
        ));
  }

  void _scrollToTransactions() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final target = _txnsKey.currentContext;
      if (target != null) {
        Scrollable.ensureVisible(target,
            duration: const Duration(milliseconds: 220));
      } else if (_scrollCtrl.hasClients) {
        _scrollCtrl.animateTo(
            _scrollCtrl.position.maxScrollExtent.clamp(0.0, 380.0),
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOut);
      }
    });
  }

  Widget _upcomingCard() {
    final scheme = Theme.of(context).colorScheme;
    final pending = _futurePayments.where((p) => !p.paid).toList()
      ..sort((a, b) => a.dueDate.compareTo(b.dueDate));
    final today = DateUtils.dateOnly(DateTime.now());
    final next = pending.where((p) => !p.dueDate.isBefore(today)).firstOrNull;
    final overdue = pending.where((p) => p.dueDate.isBefore(today)).length;
    final total = pending.fold(0, (sum, p) => sum + p.amountPaise);
    final subtitle = [
      if (next != null) 'Due ${DateFormat('d MMM').format(next.dueDate)}',
      if (overdue > 0) '$overdue overdue',
    ].join(' · ');
    return DashboardPanel(
        padding: EdgeInsets.zero,
        child: ListTile(
          key: _guideAnchors[HomeGuideTarget.payments],
          onTap: _openFuturePayments,
          leading: CircleAvatar(
              backgroundColor: scheme.primaryContainer,
              child: Icon(Icons.calendar_month_outlined,
                  color: scheme.onPrimaryContainer)),
          title: const Text('Upcoming Payments',
              style: TextStyle(fontWeight: FontWeight.w700)),
          subtitle: Text(subtitle.isEmpty ? 'No pending payments' : subtitle),
          trailing: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 105),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Flexible(
                    child: DecoratedBox(
                        decoration: BoxDecoration(
                            color: scheme.primaryContainer,
                            borderRadius: BorderRadius.circular(18)),
                        child: Padding(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 8, vertical: 6),
                            child: FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Text(FuturePayment.formatAmount(total),
                                    style: TextStyle(
                                        fontWeight: FontWeight.w700,
                                        color: scheme.onPrimaryContainer)))))),
                Icon(Icons.chevron_right, color: scheme.primary),
              ])),
        ));
  }

  Widget _transactionControls(Map<String, String> names) => Padding(
        key: _txnsKey,
        padding: const EdgeInsets.fromLTRB(12, 4, 8, 6),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Icon(Icons.receipt_long_outlined,
                color: Theme.of(context).colorScheme.primary),
            const SizedBox(width: 8),
            Expanded(
                child: Text('Transactions',
                    style: Theme.of(context)
                        .textTheme
                        .titleMedium
                        ?.copyWith(fontWeight: FontWeight.w700))),
            IconButton(
                tooltip: _searchOpen ? 'Close search' : 'Search transactions',
                onPressed: () => setState(() {
                      _searchOpen = !_searchOpen;
                      if (!_searchOpen) _query = '';
                    }),
                icon: Icon(_searchOpen ? Icons.close : Icons.search)),
            IconButton(
                tooltip: 'Filter transactions',
                onPressed: _advancedFilters,
                icon: Icon(_categoryFilter.isNotEmpty ||
                        _accountFilter != null ||
                        _range != null
                    ? Icons.filter_alt
                    : Icons.filter_alt_outlined)),
          ]),
          if (_searchOpen)
            TextFormField(
                initialValue: _query,
                autofocus: _tab == 0,
                onChanged: (value) => setState(() => _query = value),
                decoration: const InputDecoration(
                    labelText: 'Search transactions',
                    prefixIcon: Icon(Icons.search))),
          Wrap(spacing: 6, children: [
            for (final (key, label, icon) in [
              ('all', 'All', Icons.check),
              ('debit', 'Spent', Icons.arrow_upward),
              ('credit', 'Received', Icons.arrow_downward),
              if (_filter == 'untagged')
                ('untagged', 'Untagged', Icons.label_outline),
            ])
              ChoiceChip(
                  label: Text(label),
                  selected: _filter == key,
                  avatar: Icon(icon, size: 16),
                  showCheckmark: false,
                  onSelected: (_) => setState(() => _filter = key)),
          ]),
          if (_range case final DateTimeRange range)
            Text(
                '${DateFormat.yMMMd().format(range.start)} – ${DateFormat.yMMMd().format(range.end)}'),
          if (_categoryFilter.isNotEmpty || _accountFilter != null)
            Text(
                [
                  if (_categoryFilter.isNotEmpty)
                    _categoryFilter.length == 1
                        ? categoryLabel(_categoryFilter.single)
                        : 'Selected categories',
                  if (_accountFilter case final String account)
                    names[account] ?? legacyAccountLabel(account),
                ].join(' · '),
                style: Theme.of(context).textTheme.bodySmall),
        ]),
      );

  Future<void> _advancedFilters() async {
    final categories = await DB.categories();
    if (!mounted) return;
    final choice = await showTransactionFilters(context,
        categories: categories,
        accounts: _accounts,
        selectedCategories: _categoryFilter,
        account: _accountFilter,
        range: _range);
    if (choice == null || !mounted) return;
    setState(() {
      _categoryFilter = choice.categories;
      _accountFilter = choice.account;
      _range = choice.range;
      _loading = true;
    });
    await _load();
    _scrollToTransactions();
  }

  Widget _transactionRow(
      Rec row, Map<String, String> names, Map<String, Color> categoryColors) {
    final ref = row['ref'] as String;
    final checked = _selectedEntries.contains(ref);
    final scheme = Theme.of(context).colorScheme;
    return Padding(
        padding: const EdgeInsets.only(bottom: 4),
        child: Dismissible(
          key: ValueKey(ref),
          direction: _selectingEntries
              ? DismissDirection.none
              : DismissDirection.horizontal,
          background: _swipe(Icons.edit_outlined, scheme.primaryContainer,
              scheme.onPrimaryContainer, AlignmentDirectional.centerStart),
          secondaryBackground: _swipe(
              Icons.delete_outline,
              scheme.errorContainer,
              scheme.onErrorContainer,
              AlignmentDirectional.centerEnd),
          confirmDismiss: (direction) async {
            if (direction == DismissDirection.startToEnd) {
              await _edit(row);
            } else {
              await _confirmDeleteEntries([ref]);
            }
            return false;
          },
          child: TransactionRow(
              row: row,
              accountNames: names,
              categoryIcon: _remarkIcon,
              categoryColors: categoryColors,
              onTap: _selectingEntries
                  ? () => _toggleEntry(ref)
                  : () => _edit(row),
              onLongPress: () => _toggleEntry(ref),
              selected: _selectingEntries ? checked : null),
        ));
  }

  Widget _swipe(IconData icon, Color background, Color foreground,
          AlignmentDirectional align) =>
      Container(
          alignment: align,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          decoration: BoxDecoration(
              color: background, borderRadius: BorderRadius.circular(13)),
          child: Icon(icon, color: foreground));

  Future<void> _edit(Rec row) async {
    if (row['type'] != 'self') {
      await _addManual(existing: row);
    } else if (row['finance_account_id'] != null ||
        row['transfer_account_id'] != null) {
      if (await showTransferEditor(context, _accounts, existing: row) &&
          mounted) {
        await _load();
      }
    } else {
      _showSnack('This transfer was matched from a bank statement');
    }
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
                                CurrencyDisplay.format(opening),
                                scheme.onPrimary,
                              ),
                            ),
                            Expanded(
                              child: _statBox(
                                'Closing',
                                CurrencyDisplay.format(closing),
                                scheme.onPrimary,
                              ),
                            ),
                            Expanded(
                              child: _statBox(
                                'Net',
                                '${netChange >= 0 ? '+' : '-'}${CurrencyDisplay.format(netChange.abs())}',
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
                            color: scheme.onPrimary.withValues(alpha: 0.14),
                            borderRadius: BorderRadius.circular(14),
                          ),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text(
                                'Spent ${CurrencyDisplay.format(spent)}',
                                style: TextStyle(
                                  color: scheme.onPrimary,
                                  fontWeight: FontWeight.w600,
                                  fontSize: 12.5,
                                ),
                              ),
                              Text(
                                'Received ${CurrencyDisplay.format(received)}',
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
                          activeColor: FinanceColors.of(context).expense,
                        ),
                        _detailPill(
                          index: 1,
                          label: 'Received (${recvTxns.length})',
                          icon: Icons.arrow_downward_rounded,
                          activeColor: FinanceColors.of(context).income,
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
    final finance = FinanceColors.of(context);
    final color =
        isSelf ? scheme.primary : (debit ? finance.expense : finance.income);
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
          semanticsLabel:
              '${isSelf ? 'Self transfer' : (debit ? 'Expense' : 'Income')}, ${_amount(t['amount'])}',
          style: TextStyle(
              fontSize: 15, fontWeight: FontWeight.w700, color: color),
        ),
      ),
    );
  }
}
