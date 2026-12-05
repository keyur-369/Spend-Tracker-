import 'dart:async';
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:home_widget/home_widget.dart';
import 'package:intl/intl.dart';
import 'package:quick_actions/quick_actions.dart';

import 'app_lock_service.dart';
import 'db.dart';
import 'firebase_sync.dart';
import 'future_payments.dart';
import 'future_payments_screen.dart';
import 'home_guide.dart';
import 'login_screen.dart';
import 'messages.dart';
import 'month_report.dart';
import 'pdf_importer.dart';
import 'settings_screen.dart';
import 'sms_parser.dart';
import 'supabase_backup.dart';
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
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> with WidgetsBindingObserver {
  DateTime _month = DateTime(DateTime.now().year, DateTime.now().month);
  bool _loading = true;
  String _filter = 'all'; // 'all', 'debit', 'credit', 'untagged'
  String? _selectedRemark;
  final _scrollCtrl = ScrollController();
  final _txnsKey = GlobalKey();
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
  List<Rec> _byRemark = [];
  List<Rec> _untagged = [];
  List<Rec> _all = [];
  List<Rec> _bankBalances = [];
  List<FuturePayment> _futurePayments = [];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    AppLockService.locked.addListener(_onAppLockChanged);
    _load().then((_) {
      if (!mounted) return;
      unawaited(updateHomeWidget());
      unawaited(_maybeShowGuide());
    });
    _syncCloud();
    SupabaseBackup.schedulePending();
    unawaited(_loadFuturePayments());
    unawaited(_initShortcuts().whenComplete(() {
      _shortcutsReady = true;
      unawaited(_maybeShowGuide());
    }));
    // SMS auto-sync disabled for now; using PDF statement import & Paste SMS.
    // _init();
  }

  bool _syncing = false;

  Future<void> _syncCloud({bool manual = false}) async {
    if (_syncing) return;
    if (mounted) setState(() => _syncing = true);
    try {
      final res = await CloudSync.syncAll();
      if (!mounted) return;
      await _load();
      if (!mounted) return;
      if (!res.ok) {
        _showSnack(
          res.isOffline ? AppMessages.syncOffline : AppMessages.syncFailed,
          actionLabel: res.isOffline ? null : 'Retry',
          onAction: res.isOffline ? null : () => _syncCloud(manual: true),
        );
      } else if (manual) {
        _showSnack(AppMessages.syncSuccess);
      }
    } catch (_) {
      if (mounted) {
        _showSnack(
          AppMessages.syncFailed,
          actionLabel: 'Retry',
          onAction: () => _syncCloud(manual: true),
        );
      }
    } finally {
      if (mounted) setState(() => _syncing = false);
    }
  }

  void _showSnack(
    String message, {
    String? actionLabel,
    VoidCallback? onAction,
  }) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          content: Text(message),
          action: actionLabel != null && onAction != null
              ? SnackBarAction(label: actionLabel, onPressed: onAction)
              : null,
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
    await CloudSync.signOut();
    if (!mounted) return;
    Navigator.of(context).pushAndRemoveUntil(
      MaterialPageRoute(builder: (_) => const LoginScreen()),
      (_) => false,
    );
  }

  Future<void> _loadFuturePayments() async {
    final owner = CloudSync.uid;
    if (owner == null) return;
    try {
      final payments = await FuturePayments.list(owner);
      if (!mounted || CloudSync.uid != owner) return;
      setState(() => _futurePayments = payments);
      if (await FuturePayments.notificationsEnabled()) {
        await FuturePayments.schedule(owner, payments);
      }
    } catch (error) {
      debugPrint('Couldn’t load future payments: $error');
    }
  }

  Future<void> _openFuturePayments() async {
    final owner = CloudSync.uid;
    if (owner == null) return;
    await Navigator.of(context).push<void>(
      MaterialPageRoute(builder: (_) => FuturePaymentsScreen(owner: owner)),
    );
    if (mounted) await _loadFuturePayments();
  }

  @override
  void dispose() {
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
        (_guideChecked || _loading || !_shortcutsReady || _openedFromShortcut)) {
      return;
    }
    final owner = CloudSync.uid;
    if (owner == null) return;
    _guideOpen = true;
    try {
      if (!replay && await HomeGuideProgress.hasSeen(owner)) {
        _guideChecked = true;
        return;
      }
      await WidgetsBinding.instance.endOfFrame;
      if (!_canOpenGuide || CloudSync.uid != owner) return;
      if (!replay && (_loading || _openedFromShortcut)) return;

      if (_scrollCtrl.hasClients && _scrollCtrl.offset != 0) {
        _scrollCtrl.jumpTo(0);
        await WidgetsBinding.instance.endOfFrame;
        if (!_canOpenGuide || CloudSync.uid != owner) return;
      }
      final name = CloudSync.currentUser?.displayName?.trim();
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
      if (outcome != null && mounted && CloudSync.uid == owner) {
        await HomeGuideProgress.markSeen(owner);
      }
    } catch (error) {
      debugPrint('Couldn’t open the home guide: $error');
    } finally {
      _guideOpen = false;
    }
  }

  Future<HomeGuideOutcome?> _guideAccountAndSettings(String owner) async {
    if (!_canOpenGuide || CloudSync.uid != owner) return null;
    final action = await _openAccountMenu(guiding: true);
    if (action == _AccountAction.skipGuide) return HomeGuideOutcome.skipped;
    if (action != _AccountAction.settings ||
        !mounted ||
        !_canOpenGuide ||
        CloudSync.uid != owner) {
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
      _syncCloud();
      SupabaseBackup.schedulePending();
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
      _addManual(initialType: type);
    } else if (uri.host == 'untagged') {
      setState(() {
        _filter = 'untagged';
        _selectedRemark = null;
      });
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final ctx = _txnsKey.currentContext;
        if (ctx != null) {
          Scrollable.ensureVisible(ctx,
              duration: const Duration(milliseconds: 300),
              curve: Curves.easeOutCubic);
        }
      });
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

  Future<void> _importPdf() async {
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
      _showSnack(parts.isNotEmpty ? parts.join(', ') : AppMessages.pdfUnsupported);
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
    final from = _month.millisecondsSinceEpoch;
    final to = DateTime(_month.year, _month.month + 1).millisecondsSinceEpoch;

    try {
      final results = await Future.wait<dynamic>([
        DB.totals(from, to),
        DB.spendByRemark(from, to),
        DB.untagged(from, to),
        DB.all(from, to),
        DB.bankBalances(from),
      ]);

      final totals = results[0] as Map<String, double>;
      final byRemark = results[1] as List<Rec>;
      final untagged = results[2] as List<Rec>;
      final all = results[3] as List<Rec>;
      final balances = results[4] as List<Rec>;

      if (!mounted) return;
      setState(() {
        _spentTotal = totals['debit'] ?? 0;
        _recvTotal = totals['credit'] ?? 0;
        _byRemark = byRemark;
        _untagged = untagged;
        _all = all;
        _selectedEntries.retainAll(all.map((row) => row['ref'] as String));
        _bankBalances = balances;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _loading = false);
    }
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

  Future<void> _addManual({String initialType = 'debit'}) async {
    if (_addDialogOpen) return;
    _addDialogOpen = true;
    final amt = TextEditingController();
    final rem = TextEditingController();
    var type = initialType;
    var paymentType = 'cash';
    String? inlineError;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          scrollable: true,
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
            TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Cancel')),
            FilledButton(
                onPressed: () {
                  final a = double.tryParse(amt.text.trim());
                  if (a == null || a <= 0) {
                    setS(() => inlineError = AppMessages.enterValidAmount);
                    return;
                  }
                  if (rem.text.trim().isEmpty) {
                    setS(() => inlineError = AppMessages.enterRemark);
                    return;
                  }
                  Navigator.pop(ctx, true);
                },
                child: const Text('Add')),
          ],
        ),
      ),
    );
    _addDialogOpen = false;
    if (ok != true) return;
    final a = double.parse(amt.text.trim());
    await DB.addManual(a, type, rem.text, party: paymentType);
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

  Future<void> _confirmDeleteEntries() async {
    if (_deletingEntries || _selectedEntries.isEmpty) return;
    final refs = _selectedEntries.toList();
    final count = refs.length;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        icon: Icon(Icons.delete_outline_rounded, color: _red),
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
              style: FilledButton.styleFrom(backgroundColor: _red),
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
    final user = CloudSync.currentUser;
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
            child: ValueListenableBuilder<SyncState>(
              valueListenable: CloudSync.syncState,
              builder: (context, state, child) {
                final syncing = state == SyncState.syncing;
                final syncFailed =
                    state == SyncState.failed || state == SyncState.offline;
                return Column(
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
                          const SizedBox(height: 4),
                          Semantics(
                            liveRegion: true,
                            child: Text(
                              state == SyncState.offline
                                  ? 'Offline'
                                  : CloudSync.statusText,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: syncFailed
                                    ? scheme.error
                                    : scheme.onSurfaceVariant,
                              ),
                            ),
                          ),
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
                      leading: syncing
                          ? const SizedBox.square(
                              dimension: 20,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.sync_rounded),
                      title: const Text('Sync now'),
                      subtitle: guiding
                          ? const Text(
                              'Sync your transactions with your cloud account.',
                            )
                          : null,
                      onTap: guiding || syncing
                          ? null
                          : () => _syncCloud(manual: true),
                    ),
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
                              'Manage App Lock, privacy, sync, and reports.',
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
                );
              },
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
        final replay = await Navigator.of(context).push<bool>(
          MaterialPageRoute(
            builder: (_) => SettingsScreen(selectedMonth: _month),
          ),
        );
        await _maybeShowGuide(replay: replay == true);
      case _AccountAction.signOut:
        await _signOut();
      case _AccountAction.skipGuide:
        break;
    }
  }

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final canNext = _month.isBefore(DateTime(now.year, now.month));
    final scheme = Theme.of(context).colorScheme;
    final page = Scaffold(
      appBar: _selectingEntries ? _entrySelectionBar() : AppBar(
        centerTitle: true,
        scrolledUnderElevation: 0,
        leading: IconButton(
          key: _guideAnchors[HomeGuideTarget.account],
          tooltip: 'Account',
          onPressed: _showAccountMenu,
          icon: CircleAvatar(
            radius: 15,
            backgroundColor: scheme.primaryContainer,
            child: Icon(
              Icons.person_outline_rounded,
              size: 18,
              color: scheme.onPrimaryContainer,
            ),
          ),
        ),
        titleSpacing: 0,
        title: FittedBox(
          fit: BoxFit.scaleDown,
          child: Container(
            key: _guideAnchors[HomeGuideTarget.month],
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
                        fontSize: 15, fontWeight: FontWeight.w700)),
                IconButton(
                    visualDensity: VisualDensity.compact,
                    icon: const Icon(Icons.chevron_right),
                    onPressed: canNext ? () => _shift(1) : null),
              ],
            ),
          ),
        ),
        actions: [
          IconButton(
              visualDensity: VisualDensity.compact,
              icon: const Icon(Icons.summarize_outlined),
              tooltip: 'Month report',
              onPressed: () => _openMonthReport(_month)),
          IconButton(
              key: _guideAnchors[HomeGuideTarget.sms],
              visualDensity: VisualDensity.compact,
              icon: const Icon(Icons.content_paste_outlined),
              tooltip: 'Paste SMS',
              onPressed: _pasteSms),
          IconButton(
              key: _guideAnchors[HomeGuideTarget.statement],
              visualDensity: VisualDensity.compact,
              icon: const Icon(Icons.picture_as_pdf_outlined),
              tooltip: 'Import bank statement PDF',
              onPressed: _importPdf),
        ],
      ),
      body: Stack(
        children: [
          if (_loading)
            const _HomeSkeleton()
          else
            _unifiedScreen(),
          if (!_selectingEntries)
            Positioned(
              left: 16,
              right: 16,
              bottom: 20,
              child: SafeArea(
                top: false,
                child: _floatingBottomBar(),
              ),
            ),
        ],
      ),
    );
    return PopScope(
      canPop: !_selectingEntries,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _selectingEntries) _stopSelectingEntries();
      },
      child: page,
    );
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
                : _confirmDeleteEntries,
            icon: const Icon(Icons.delete_outline_rounded),
          ),
        ],
      );

  Widget _floatingBottomBar() {
    final scheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final hasData = _all.isNotEmpty;
    final tabs = <({
      String key,
      String label,
      IconData icon,
      IconData activeIcon,
      int? count,
      bool alert,
    })>[
      (
        key: 'all',
        label: 'All',
        icon: Icons.receipt_long_outlined,
        activeIcon: Icons.receipt_long_rounded,
        count: _all.length,
        alert: false,
      ),
      (
        key: 'debit',
        label: 'Spent',
        icon: Icons.arrow_upward_rounded,
        activeIcon: Icons.arrow_upward_rounded,
        count: null,
        alert: false,
      ),
      (
        key: 'credit',
        label: 'Received',
        icon: Icons.arrow_downward_rounded,
        activeIcon: Icons.arrow_downward_rounded,
        count: null,
        alert: false,
      ),
      if (_untagged.isNotEmpty)
        (
          key: 'untagged',
          label: 'Untagged',
          icon: Icons.label_outline_rounded,
          activeIcon: Icons.label_rounded,
          count: _untagged.length,
          alert: true,
        ),
    ];

    final rawIndex = _selectedRemark != null
        ? -1
        : tabs.indexWhere((t) => t.key == _filter);
    final activeIndex = rawIndex >= 0 ? rawIndex : 0;

    return Row(
      mainAxisAlignment:
          hasData ? MainAxisAlignment.start : MainAxisAlignment.end,
      children: [
        if (hasData) ...[
          Expanded(
            child: Container(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(24),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: isDark ? 0.32 : 0.10),
                    blurRadius: 18,
                    offset: const Offset(0, 6),
                  ),
                ],
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(24),
                child: BackdropFilter(
                  filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
                  child: Container(
                    padding: const EdgeInsets.all(4),
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [
                          scheme.surface.withValues(alpha: isDark ? 0.72 : 0.82),
                          scheme.surfaceContainerHighest
                              .withValues(alpha: isDark ? 0.55 : 0.65),
                        ],
                      ),
                      borderRadius: BorderRadius.circular(24),
                      border: Border.all(
                        color: Colors.white
                            .withValues(alpha: isDark ? 0.14 : 0.7),
                        width: 1.1,
                      ),
                    ),
                    child: LayoutBuilder(
                      builder: (context, constraints) {
                        final count = tabs.length;
                        final pillW = constraints.maxWidth / count;
                        final showIndicator = _selectedRemark == null;
                        return Stack(
                          alignment: Alignment.centerLeft,
                          children: [
                            if (showIndicator)
                              AnimatedPositioned(
                                duration: const Duration(milliseconds: 360),
                                curve: Curves.easeOutBack,
                                left: activeIndex * pillW,
                                top: 0,
                                bottom: 0,
                                width: pillW,
                                child: TweenAnimationBuilder<double>(
                                  key: ValueKey<int>(activeIndex),
                                  tween: Tween(begin: 0.88, end: 1.0),
                                  duration: const Duration(milliseconds: 320),
                                  curve: Curves.elasticOut,
                                  builder: (_, scale, child) => Transform.scale(
                                    scaleX: scale,
                                    scaleY: 1.0 + (1.0 - scale) * 0.45,
                                    child: child,
                                  ),
                                  child: Container(
                                    decoration: BoxDecoration(
                                      gradient: LinearGradient(
                                        begin: Alignment.topCenter,
                                        end: Alignment.bottomCenter,
                                        colors: [
                                          scheme.primaryContainer
                                              .withValues(alpha: 0.92),
                                          scheme.primary
                                              .withValues(alpha: 0.22),
                                        ],
                                      ),
                                      borderRadius: BorderRadius.circular(19),
                                      border: Border.all(
                                        color: Colors.white.withValues(
                                            alpha: isDark ? 0.24 : 0.75),
                                        width: 1,
                                      ),
                                      boxShadow: [
                                        BoxShadow(
                                          color: scheme.primary
                                              .withValues(alpha: 0.18),
                                          blurRadius: 10,
                                          offset: const Offset(0, 2),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            Row(
                              children: [
                                for (final t in tabs)
                                  _filterPill(
                                    t.key,
                                    t.label,
                                    t.icon,
                                    t.activeIcon,
                                    t.count,
                                    alert: t.alert,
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
          ),
          const SizedBox(width: 8),
        ],
        _floatingAddButton(),
      ],
    );
  }

  Widget _floatingAddButton() {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      key: _guideAnchors[HomeGuideTarget.manual],
      color: scheme.primary,
      elevation: 5,
      shadowColor: scheme.primary.withValues(alpha: 0.35),
      borderRadius: BorderRadius.circular(22),
      child: InkWell(
        borderRadius: BorderRadius.circular(22),
        onTap: () {
          HapticFeedback.vibrate();
          _addManual();
        },
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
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
                  fontSize: 13.5,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _unifiedScreen() {
    final scheme = Theme.of(context).colorScheme;

    // Filter transactions for the unified list
    final filtered = _all.where((t) {
      final type = t['type'] as String;
      final remark = (t['remark'] as String?)?.trim();
      final hasRemark = remark != null && remark.isNotEmpty;
      if (_selectedRemark != null && remark != _selectedRemark) return false;
      switch (_filter) {
        case 'debit':
          return type == 'debit';
        case 'credit':
          return type == 'credit';
        case 'untagged':
          return !hasRemark && type != 'self';
        default:
          return true;
      }
    }).toList();

    // Group filtered transactions by day
    final dayItems = <Object>[];
    String? lastDay;
    for (final t in filtered) {
      final d = DateTime.fromMillisecondsSinceEpoch(t['date'] as int);
      final key = DateFormat('yyyyMMdd').format(d);
      if (key != lastDay) {
        dayItems.add(DateFormat('EEE, d MMM yyyy').format(d));
        lastDay = key;
      }
      dayItems.add(t);
    }

    final now = DateTime.now();
    final isCurrentMonth =
        _month.year == now.year && _month.month == now.month;
    final reportMonth = _reportReadyMonth();

    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        controller: _scrollCtrl,
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
        children: [
          _heroCard(),
          if (isCurrentMonth) ...[
            const SizedBox(height: 12),
            Card(
              margin: EdgeInsets.zero,
              child: ListTile(
                key: _guideAnchors[HomeGuideTarget.payments],
                leading: const Icon(Icons.event_note_outlined),
                title: const Text('Future Payments'),
                subtitle: Text(
                  'Due in ${DateFormat('MMMM').format(FuturePayment.nextMonth(now))}',
                ),
                trailing: Text(
                  FuturePayment.formatAmount(
                    FuturePayment.nextMonthTotal(_futurePayments, now),
                  ),
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                onTap: _openFuturePayments,
              ),
            ),
          ],
          if (reportMonth != null && _all.isNotEmpty) ...[
            const SizedBox(height: 12),
            Card(
              elevation: 0,
              margin: EdgeInsets.zero,
              color: scheme.primaryContainer.withValues(alpha: 0.5),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(18)),
              clipBehavior: Clip.antiAlias,
              child: ListTile(
                onTap: () => _openMonthReport(reportMonth),
                leading: CircleAvatar(
                  backgroundColor: scheme.primary.withValues(alpha: 0.15),
                  child: Icon(Icons.summarize_rounded,
                      color: scheme.primary, size: 20),
                ),
                title: const Text(
                  AppMessages.reportReadyTitle,
                  style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
                ),
                subtitle: Text(
                  AppMessages.reportReadyBody(
                    DateFormat('MMMM yyyy').format(reportMonth),
                  ),
                  style: TextStyle(
                      fontSize: 12, color: scheme.onSurfaceVariant),
                ),
                trailing: Icon(Icons.chevron_right_rounded,
                    color: scheme.primary),
              ),
            ),
          ],
          if (_all.isEmpty) ...[
            const SizedBox(height: 16),
            EmptyState(
              icon: Icons.receipt_long_rounded,
              title: isCurrentMonth
                  ? AppMessages.emptyMonthTitle
                  : AppMessages.emptySpecificMonth(
                      DateFormat('MMMM yyyy').format(_month),
                    ),
              message: AppMessages.emptyMonthBody,
              secondaryActionLabel: 'Import PDF',
              onSecondaryAction: _importPdf,
            ),
          ] else ...[
            if (_byRemark.isNotEmpty) ...[
              const SizedBox(height: 16),
              SizedBox(
                height: 40,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: _byRemark.length,
                  separatorBuilder: (_, __) => const SizedBox(width: 8),
                  itemBuilder: (_, i) {
                    final r = _byRemark[i];
                    final remark = r['remark'] as String;
                    final selected = _selectedRemark == remark;
                    return FilterChip(
                      selected: selected,
                      showCheckmark: false,
                      avatar: Icon(_remarkIcon(remark), size: 16),
                      label: Text('${_cap(remark)} ${_amount(r['total'])}'),
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14)),
                      onSelected: _selectingEntries
                          ? null
                          : (_) {
                              HapticFeedback.heavyImpact();
                              setState(() {
                                _selectedRemark = selected ? null : remark;
                                if (_selectedRemark != null) _filter = 'all';
                              });
                            },
                    );
                  },
                ),
              ),
            ],
            const SizedBox(height: 10),
            SizedBox(key: _txnsKey, height: 0),
            if (dayItems.isEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: _buildEmptyFilterState(),
              )
            else
              for (final item in dayItems)
                if (item is String)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(4, 12, 4, 6),
                    child: Text(
                      item,
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 0.4,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  )
                else
                  _unifiedTxnCard(item as Rec),
          ],
        ],
      ),
    );
  }

  Widget _buildEmptyFilterState() {
    if (_selectedRemark != null) {
      return EmptyState(
        icon: Icons.search_off_rounded,
        title: AppMessages.emptySearchTitle,
        message: AppMessages.emptySearchBody,
        actionLabel: 'Clear filter',
        onAction: () => setState(() {
          _selectedRemark = null;
          _filter = 'all';
        }),
      );
    }
    switch (_filter) {
      case 'untagged':
        return const EmptyState(
          icon: Icons.task_alt_rounded,
          title: AppMessages.emptyFilterTitle,
          message: AppMessages.emptyUntaggedBody,
        );
      case 'debit':
        return const EmptyState(
          icon: Icons.arrow_upward_rounded,
          title: AppMessages.emptyFilterTitle,
          message: AppMessages.emptySpentBody,
        );
      case 'credit':
        return const EmptyState(
          icon: Icons.arrow_downward_rounded,
          title: AppMessages.emptyFilterTitle,
          message: AppMessages.emptyReceivedBody,
        );
      default:
        return EmptyState(
          icon: Icons.search_off_rounded,
          title: AppMessages.emptySearchTitle,
          message: AppMessages.emptySearchBody,
          actionLabel: 'Clear filter',
          onAction: () => setState(() {
            _selectedRemark = null;
            _filter = 'all';
          }),
        );
    }
  }

  Widget _filterPill(
    String key,
    String label,
    IconData icon,
    IconData activeIcon,
    int? count, {
    bool alert = false,
  }) {
    final scheme = Theme.of(context).colorScheme;
    final selected = _filter == key && _selectedRemark == null;
    final fg = selected
        ? scheme.onPrimaryContainer
        : (alert ? _red : scheme.onSurfaceVariant);
    return Expanded(
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () {
          HapticFeedback.heavyImpact();
          setState(() {
            _filter = key;
            _selectedRemark = null;
          });
        },
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 6),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Stack(
                clipBehavior: Clip.none,
                children: [
                  Icon(
                    selected ? activeIcon : icon,
                    size: 18,
                    color: fg,
                  ),
                  if (count != null && count > 0)
                    Positioned(
                      right: -12,
                      top: -4,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 4, vertical: 1),
                        decoration: BoxDecoration(
                          color: alert ? _red : scheme.primary,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          count > 99 ? '99+' : '$count',
                          style: TextStyle(
                            color: alert ? Colors.white : scheme.onPrimary,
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
                  fontSize: 10.5,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  color: fg,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _unifiedTxnCard(Rec t) {
    final scheme = Theme.of(context).colorScheme;
    final ref = t['ref'] as String;
    final checked = _selectedEntries.contains(ref);
    final type = t['type'] as String;
    final isSelf = type == 'self';
    final debit = type == 'debit';
    final color = isSelf ? scheme.primary : (debit ? _red : _green);
    final remark = (t['remark'] as String?)?.trim();
    final hasRemark = remark != null && remark.isNotEmpty;
    final party = (t['party'] as String?)?.trim() ?? '';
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
          color: (!hasRemark && !isSelf)
              ? scheme.primary.withValues(alpha: 0.35)
              : scheme.outlineVariant.withValues(alpha: 0.4),
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: ListTile(
        selected: checked,
        selectedTileColor: scheme.primaryContainer,
        onTap: _selectingEntries
            ? () => _toggleEntry(ref)
            : isSelf
                ? null
                : () => _tag(party, initial: hasRemark ? remark : null),
        onLongPress: _selectingEntries ? null : () => _toggleEntry(ref),
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
        leading: _selectingEntries
            ? Checkbox(
                value: checked,
                semanticLabel:
                    'Select ${isSelf ? 'self transfer' : (remark?.isNotEmpty == true ? remark : party)}, ${_amount(t['amount'])}, $dateLabel',
                onChanged: _deletingEntries ? null : (_) => _toggleEntry(ref),
              )
            : CircleAvatar(
                backgroundColor: color.withValues(alpha: 0.12),
                child: Icon(
                  isSelf
                      ? Icons.swap_horiz_rounded
                      : hasRemark
                          ? _remarkIcon(remark)
                          : (debit ? Icons.arrow_upward : Icons.arrow_downward),
                  color: color,
                  size: 20,
                ),
              ),
        title: isSelf
            ? const Text(
                'Self Transfer',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontWeight: FontWeight.w600),
              )
            : hasRemark
                ? Text.rich(
                    TextSpan(
                      children: [
                        TextSpan(
                          text: _cap(remark),
                          style: const TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        if (party.isNotEmpty)
                          TextSpan(
                            text: '  $party',
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w400,
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                      ],
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  )
                : Text(
                    party.isNotEmpty ? party : 'Unknown',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 14.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
        subtitle: Row(
          children: [
            Flexible(
              child: Text(
                isSelf && party.isNotEmpty ? '$party · $dateLabel' : dateLabel,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12,
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ),
            if (!hasRemark && !isSelf) ...[
              const SizedBox(width: 6),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                decoration: BoxDecoration(
                  color: scheme.primaryContainer.withValues(alpha: 0.7),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  'Tap to tag',
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w600,
                    color: scheme.onPrimaryContainer,
                  ),
                ),
              ),
            ],
          ],
        ),
        trailing: Text(
          '${isSelf ? '' : (debit ? '-' : '+')}${_amount(t['amount'])}',
          style: TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w700,
            color: color,
          ),
        ),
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
          ] else if (_all.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              AppMessages.emptyBankHint,
              style: TextStyle(
                fontSize: 11.5,
                color: scheme.onPrimary.withValues(alpha: 0.78),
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

  // Reusable EmptyState widget
}

class EmptyState extends StatelessWidget {
  const EmptyState({
    super.key,
    required this.icon,
    required this.title,
    required this.message,
    this.actionLabel,
    this.onAction,
    this.secondaryActionLabel,
    this.onSecondaryAction,
  });

  final IconData icon;
  final String title;
  final String message;
  final String? actionLabel;
  final VoidCallback? onAction;
  final String? secondaryActionLabel;
  final VoidCallback? onSecondaryAction;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 28),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: scheme.outlineVariant.withValues(alpha: 0.4),
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: scheme.primaryContainer.withValues(alpha: 0.6),
              shape: BoxShape.circle,
            ),
            child: Icon(icon, size: 32, color: scheme.primary),
          ),
          const SizedBox(height: 12),
          Text(
            title,
            style: Theme.of(context).textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 4),
          Text(
            message,
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
            textAlign: TextAlign.center,
          ),
          if ((actionLabel != null && onAction != null) ||
              (secondaryActionLabel != null && onSecondaryAction != null)) ...[
            const SizedBox(height: 16),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              alignment: WrapAlignment.center,
              children: [
                if (actionLabel != null && onAction != null)
                  FilledButton(
                    onPressed: onAction,
                    child: Text(actionLabel!),
                  ),
                if (secondaryActionLabel != null && onSecondaryAction != null)
                  FilledButton.tonal(
                    onPressed: onSecondaryAction,
                    child: Text(secondaryActionLabel!),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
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

class _HomeSkeleton extends StatefulWidget {
  const _HomeSkeleton();

  @override
  State<_HomeSkeleton> createState() => _HomeSkeletonState();
}

class _HomeSkeletonState extends State<_HomeSkeleton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;
  late final Animation<double> _pulse;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
    )..repeat(reverse: true);
    _pulse = CurvedAnimation(parent: _ctrl, curve: Curves.easeInOut);
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  Widget _box(Color color, double width, double height, {double radius = 8}) {
    return Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(radius),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return AnimatedBuilder(
      animation: _pulse,
      builder: (context, _) {
        final base = Color.lerp(
          scheme.surfaceContainerHighest.withValues(alpha: 0.55),
          scheme.surfaceContainerHighest.withValues(alpha: 0.9),
          _pulse.value,
        )!;
        final heroTint = Color.lerp(
          scheme.primary.withValues(alpha: 0.16),
          scheme.primary.withValues(alpha: 0.28),
          _pulse.value,
        )!;
        final heroChip = Colors.white.withValues(alpha: 0.28);

        return ListView(
          physics: const NeverScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
          children: [
            // Hero card skeleton matching _heroCard()
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: heroTint,
                borderRadius: BorderRadius.circular(20),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      _box(heroChip, 104, 14, radius: 6),
                      _box(heroChip, 92, 24, radius: 8),
                    ],
                  ),
                  const SizedBox(height: 14),
                  Row(
                    children: [
                      Expanded(child: _box(heroChip, double.infinity, 54, radius: 14)),
                      const SizedBox(width: 8),
                      Expanded(child: _box(heroChip, double.infinity, 54, radius: 14)),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 20),
            // Section toggle skeleton matching _sectionToggle()
            Container(
              padding: const EdgeInsets.all(4),
              decoration: BoxDecoration(
                color: scheme.surfaceContainerHighest.withValues(alpha: 0.45),
                borderRadius: BorderRadius.circular(20),
              ),
              child: Row(
                children: [
                  Expanded(child: _box(base, double.infinity, 40, radius: 16)),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Center(child: _box(base, 96, 16, radius: 8)),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
            // Remark category list skeletons
            for (var i = 0; i < 5; i++) ...[
              Container(
                margin: const EdgeInsets.only(bottom: 10),
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                decoration: BoxDecoration(
                  color: scheme.surfaceContainerLow,
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(
                    color: scheme.outlineVariant.withValues(alpha: 0.35),
                  ),
                ),
                child: Row(
                  children: [
                    _box(base, 40, 40, radius: 20),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          _box(base, i.isEven ? 110 : 88, 14, radius: 6),
                          const SizedBox(height: 6),
                          _box(base, 64, 11, radius: 5),
                        ],
                      ),
                    ),
                    _box(base, 62, 16, radius: 6),
                  ],
                ),
              ),
            ],
          ],
        );
      },
    );
  }
}
