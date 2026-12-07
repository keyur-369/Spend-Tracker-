import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:permission_handler/permission_handler.dart';

import 'app_theme.dart';
import 'dashboard_widgets.dart';
import 'entry_editor_sheet.dart';
import 'future_payments.dart';

class FuturePaymentsScreen extends StatefulWidget {
  const FuturePaymentsScreen({
    super.key,
    required this.owner,
    this.embedded = false,
    this.refreshVersion = 0,
    this.onPaymentsChanged,
  });

  final String? owner;
  final bool embedded;
  final int refreshVersion;
  final ValueChanged<List<FuturePayment>>? onPaymentsChanged;

  @override
  State<FuturePaymentsScreen> createState() => FuturePaymentsScreenState();
}

enum _PaymentAction { edit, togglePaid, delete }

class FuturePaymentsScreenState extends State<FuturePaymentsScreen> {
  late final AppLifecycleListener _lifecycle;
  List<FuturePayment>? _payments;
  bool _loadFailed = false;
  bool _notificationsEnabled = false;
  bool _busy = false;
  String _filter = 'all'; // 'all', 'pending', 'paid'
  String _query = '';
  bool _searchOpen = false;

  Future<void> addPayment() {
    if (_busy || widget.owner == null || _loadFailed) return Future.value();
    return _edit();
  }

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onResume: _refresh);
    unawaited(_refresh());
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(FuturePaymentsScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.owner != widget.owner) {
      _payments = null;
      _notificationsEnabled = false;
      _loadFailed = false;
    }
    if (oldWidget.owner != widget.owner ||
        oldWidget.refreshVersion != widget.refreshVersion) {
      unawaited(_refresh());
    }
  }

  Future<void> _refresh({bool notify = false}) async {
    final owner = widget.owner;
    if (owner == null) return;
    try {
      final payments = await FuturePayments.list(owner);
      final enabled = await FuturePayments.notificationsEnabled();
      if (!mounted || widget.owner != owner) return;
      setState(() {
        _payments = payments;
        _notificationsEnabled = enabled;
        _loadFailed = false;
      });
      if (notify) widget.onPaymentsChanged?.call(payments);
      if (enabled) await FuturePayments.schedule(owner, payments);
    } catch (_) {
      if (mounted) setState(() => _loadFailed = true);
    }
  }

  Future<void> _change(Future<void> Function() change) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await change();
      await _refresh(notify: true);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
              content: Text('Couldn’t update this payment. Try again.')),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _edit([FuturePayment? payment]) async {
    final owner = widget.owner;
    if (owner == null) return;
    final details = await EntryEditorSheet.show<_PaymentDetails>(
      context,
      (_) => _PaymentEditor(payment: payment),
    );
    if (details == null || !mounted) return;

    await _change(() => FuturePayments.save(
          owner,
          payment: payment,
          name: details.name,
          amountPaise: details.amountPaise,
          dueDate: details.dueDate,
        ));
  }

  Future<void> _enableNotifications() async {
    final permission = await Permission.notification.request();
    if (!mounted) return;
    if (!permission.isGranted || !await FuturePayments.notificationsEnabled()) {
      if (permission.isPermanentlyDenied || permission.isGranted) {
        await openAppSettings();
      }
    }
    if (mounted) await _refresh();
  }

  Future<void> _act(_PaymentAction action, FuturePayment payment) async {
    final owner = widget.owner;
    if (owner == null) return;
    switch (action) {
      case _PaymentAction.edit:
        await _edit(payment);
      case _PaymentAction.togglePaid:
        await _change(() => FuturePayments.togglePaid(owner, payment));
      case _PaymentAction.delete:
        final confirmed = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('Delete payment?'),
            content: Text(payment.name),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('Delete'),
              ),
            ],
          ),
        );
        if (confirmed == true && mounted) {
          await _change(() => FuturePayments.delete(owner, payment));
        }
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final payments = _payments;
    final now = DateTime.now();
    final today = DateUtils.dateOnly(now);
    final month = FuturePayment.nextMonth(now);

    return Scaffold(
      backgroundColor: widget.embedded ? Colors.transparent : null,
      appBar: CurvedGradientAppBar(
        title: 'Future Payments',
        icon: Icons.event_note_outlined,
        automaticallyImplyLeading: !widget.embedded,
        actions: [
          IconButton(
            tooltip: 'Refresh payments',
            onPressed: _busy ? null : _refresh,
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      floatingActionButton: widget.embedded || payments == null || _loadFailed
          ? null
          : FloatingActionButton.extended(
              onPressed: _busy ? null : () => _edit(),
              backgroundColor: scheme.primary,
              foregroundColor: scheme.onPrimary,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(22),
              ),
              icon: const Icon(Icons.add_rounded),
              label: const Text('Add payment'),
            ),
      body: widget.owner == null
          ? const Center(child: Text('Sign in to manage future payments'))
          : _loadFailed
              ? Center(
                  child: FilledButton(
                    onPressed: _refresh,
                    child: const Text('Retry loading payments'),
                  ),
                )
              : payments == null
                  ? const Center(child: CircularProgressIndicator())
                  : Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 640),
                        child: ListView(
                          padding: EdgeInsets.fromLTRB(
                              12,
                              CurvedGradientAppBar.contentTopSpacing,
                              12,
                              widget.embedded
                                  ? 16 + MediaQuery.paddingOf(context).bottom
                                  : 100),
                          children: [
                            _PaymentSummary(
                              month: month,
                              totalPaise:
                                  FuturePayment.nextMonthTotal(payments, now),
                            ),
                            if (!_notificationsEnabled &&
                                payments.any((payment) => !payment.paid)) ...[
                              const SizedBox(height: 10),
                              DashboardPanel(
                                padding: EdgeInsets.zero,
                                child: ListTile(
                                  leading: CircleAvatar(
                                    backgroundColor: scheme.primaryContainer,
                                    foregroundColor: scheme.onPrimaryContainer,
                                    child: const Icon(
                                        Icons.notifications_outlined),
                                  ),
                                  title: const Text('Enable reminders',
                                      style: TextStyle(
                                          fontWeight: FontWeight.w700)),
                                  subtitle: const Text(
                                    'Get notified 3 days before a bill is due.',
                                  ),
                                  trailing: Icon(Icons.chevron_right_rounded,
                                      color: scheme.primary),
                                  onTap: _enableNotifications,
                                ),
                              ),
                            ],
                            const SizedBox(height: 10),
                            _paymentsPanel(payments, today),
                          ],
                        ),
                      ),
                    ),
    );
  }

  Widget _paymentsPanel(List<FuturePayment> payments, DateTime today) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final query = _query.trim().toLowerCase();
    final filtered = payments.where((payment) {
      if (_filter == 'pending' && payment.paid) return false;
      if (_filter == 'paid' && !payment.paid) return false;
      if (query.isNotEmpty) {
        final dateText =
            DateFormat('d MMM yyyy').format(payment.dueDate).toLowerCase();
        final amountText = FuturePayment.formatAmount(payment.amountPaise);
        if (!'${payment.name} $dateText $amountText'
            .toLowerCase()
            .contains(query)) {
          return false;
        }
      }
      return true;
    }).toList();

    final groups = <DateTime, ({List<FuturePayment> rows, int totalPaise})>{};
    for (final payment in filtered) {
      final month = DateTime(payment.dueDate.year, payment.dueDate.month);
      final group = groups.putIfAbsent(
          month, () => (rows: <FuturePayment>[], totalPaise: 0));
      group.rows.add(payment);
      groups[month] = (
        rows: group.rows,
        totalPaise: group.totalPaise + payment.amountPaise,
      );
    }

    return Material(
      color: scheme.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(color: scheme.outlineVariant),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _paymentControls(),
          if (filtered.isEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 10, 14, 24),
              child: Text(
                payments.isEmpty
                    ? 'No payments planned. Tap + to add an upcoming bill.'
                    : 'No payments match this view',
              ),
            )
          else
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final group in groups.entries) ...[
                    Padding(
                      padding: const EdgeInsets.fromLTRB(7, 10, 7, 5),
                      child: Row(children: [
                        Expanded(
                          child: Text(
                            DateFormat('MMMM yyyy').format(group.key),
                            style: const TextStyle(fontWeight: FontWeight.w600),
                          ),
                        ),
                        const SizedBox(width: 8),
                        ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 132),
                          child: Text(
                            '${FuturePayment.formatAmount(group.value.totalPaise)} due',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            textAlign: TextAlign.end,
                            style: theme.textTheme.bodySmall,
                          ),
                        ),
                      ]),
                    ),
                    for (final payment in group.value.rows)
                      _paymentRow(payment, today),
                  ],
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _paymentControls() => Padding(
        padding: const EdgeInsets.fromLTRB(12, 4, 8, 6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [
              Icon(Icons.event_note_outlined,
                  color: Theme.of(context).colorScheme.primary),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Scheduled payments',
                  style: Theme.of(context)
                      .textTheme
                      .titleMedium
                      ?.copyWith(fontWeight: FontWeight.w700),
                ),
              ),
              IconButton(
                tooltip: _searchOpen ? 'Close search' : 'Search payments',
                onPressed: () => setState(() {
                  _searchOpen = !_searchOpen;
                  if (!_searchOpen) _query = '';
                }),
                icon: Icon(_searchOpen ? Icons.close : Icons.search),
              ),
            ]),
            if (_searchOpen)
              TextFormField(
                initialValue: _query,
                autofocus: true,
                onChanged: (value) => setState(() => _query = value),
                decoration: const InputDecoration(
                  labelText: 'Search payments',
                  prefixIcon: Icon(Icons.search),
                ),
              ),
            Wrap(spacing: 6, children: [
              for (final (key, label, icon) in [
                ('all', 'All', Icons.check),
                ('pending', 'Pending', Icons.schedule_rounded),
                ('paid', 'Paid', Icons.check_circle_outline),
              ])
                ChoiceChip(
                  label: Text(label),
                  selected: _filter == key,
                  avatar: Icon(icon, size: 16),
                  showCheckmark: false,
                  onSelected: (_) => setState(() => _filter = key),
                ),
            ]),
          ],
        ),
      );

  Widget _paymentRow(FuturePayment payment, DateTime today) {
    final scheme = Theme.of(context).colorScheme;
    final finance = FinanceColors.of(context);
    final overdue = !payment.paid && payment.dueDate.isBefore(today);
    final status = payment.paid
        ? 'Paid'
        : overdue
            ? 'Overdue'
            : null;
    final badgeColor = overdue
        ? finance.expense
        : payment.paid
            ? finance.income
            : scheme.primary;
    final dueLabel = DateFormat('d MMM yyyy').format(payment.dueDate);
    final subtitleText =
        status == null ? 'Due $dueLabel' : 'Due $dueLabel · $status';

    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Material(
        color: scheme.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(13),
          side: BorderSide(color: scheme.outlineVariant),
        ),
        clipBehavior: Clip.antiAlias,
        child: ListTile(
          dense: true,
          visualDensity: VisualDensity.compact,
          minVerticalPadding: cardDimension(context, 5),
          minLeadingWidth: 38,
          horizontalTitleGap: 10,
          contentPadding: const EdgeInsets.symmetric(horizontal: 9),
          onTap: _busy ? null : () => _edit(payment),
          leading: Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              color: badgeColor.withValues(alpha: .13),
              borderRadius: BorderRadius.circular(11),
            ),
            child: Icon(
              payment.paid
                  ? Icons.check_circle_outline
                  : Icons.receipt_long_outlined,
              color: badgeColor,
              size: 20,
            ),
          ),
          title: Text(
            payment.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
          ),
          subtitle: Text(
            subtitleText,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 96),
                child: Text(
                  FuturePayment.formatAmount(payment.amountPaise),
                  textAlign: TextAlign.end,
                  style: TextStyle(
                    color: payment.paid
                        ? finance.income
                        : overdue
                            ? finance.expense
                            : scheme.onSurface,
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    fontFeatures: moneyFeatures,
                  ),
                ),
              ),
              const SizedBox(width: 2),
              PopupMenuButton<_PaymentAction>(
                tooltip: 'Payment actions',
                enabled: !_busy,
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(),
                iconSize: 20,
                onSelected: (action) => _act(action, payment),
                itemBuilder: (_) => [
                  const PopupMenuItem(
                    value: _PaymentAction.edit,
                    child: Text('Edit'),
                  ),
                  PopupMenuItem(
                    value: _PaymentAction.togglePaid,
                    child: Text(payment.paid ? 'Mark unpaid' : 'Mark as paid'),
                  ),
                  const PopupMenuItem(
                    value: _PaymentAction.delete,
                    child: Text('Delete'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PaymentSummary extends StatelessWidget {
  const _PaymentSummary({required this.month, required this.totalPaise});

  final DateTime month;
  final int totalPaise;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(20),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [scheme.primary, scheme.tertiary],
        ),
        boxShadow: [
          BoxShadow(
            color: scheme.primary.withValues(alpha: 0.18),
            blurRadius: 14,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Padding(
        padding: EdgeInsets.all(cardDimension(context, 14)),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Due in ${DateFormat('MMMM yyyy').format(month)}',
                    style: theme.textTheme.titleSmall?.copyWith(
                      color: scheme.onPrimary.withValues(alpha: 0.9),
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    FuturePayment.formatAmount(totalPaise),
                    style: theme.textTheme.headlineMedium?.copyWith(
                      color: scheme.onPrimary,
                      fontWeight: FontWeight.w700,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 12),
            CircleAvatar(
              backgroundColor: scheme.onPrimary.withValues(alpha: 0.14),
              foregroundColor: scheme.onPrimary,
              child: const Icon(Icons.calendar_month_outlined, size: 23),
            ),
          ],
        ),
      ),
    );
  }
}

typedef _PaymentDetails = ({String name, int amountPaise, DateTime dueDate});

class _PaymentEditor extends StatefulWidget {
  const _PaymentEditor({this.payment});

  final FuturePayment? payment;

  @override
  State<_PaymentEditor> createState() => _PaymentEditorState();
}

class _PaymentEditorState extends State<_PaymentEditor> {
  final _form = GlobalKey<FormState>();
  final _nameFocus = FocusNode();
  final _amountFocus = FocusNode();
  late final TextEditingController _name;
  late final TextEditingController _amount;
  late DateTime _date;
  bool _showErrors = false;

  @override
  void initState() {
    super.initState();
    final payment = widget.payment;
    _name = TextEditingController(text: payment?.name);
    _amount = TextEditingController(
      text: payment == null
          ? null
          : (payment.amountPaise / 100)
              .toStringAsFixed(payment.amountPaise % 100 == 0 ? 0 : 2),
    );
    _date = payment?.dueDate ?? FuturePayment.nextMonth(DateTime.now());
  }

  @override
  void dispose() {
    _name.dispose();
    _amount.dispose();
    _nameFocus.dispose();
    _amountFocus.dispose();
    super.dispose();
  }

  int? _parseAmount(String value) {
    final number = double.tryParse(value.trim());
    if (number == null || !number.isFinite || number <= 0 || number >= 1e9) {
      return null;
    }
    if (!RegExp(r'^\d*(\.\d{1,2})?$').hasMatch(value.trim())) return null;
    return (number * 100).round();
  }

  Future<void> _pickDate() async {
    FocusScope.of(context).unfocus();
    final date = await showDatePicker(
      context: context,
      initialDate: _date,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100, 12, 31),
      helpText: 'Due date',
    );
    if (date != null && mounted) setState(() => _date = date);
  }

  void _submit() {
    final amount = _parseAmount(_amount.text);
    if (!_form.currentState!.validate() || amount == null) {
      setState(() => _showErrors = true);
      (amount == null ? _amountFocus : _nameFocus).requestFocus();
      return;
    }
    Navigator.pop(context, (
      name: _name.text.trim(),
      amountPaise: amount,
      dueDate: _date,
    ));
  }

  @override
  Widget build(BuildContext context) {
    return EntryEditorSheet(
      title: widget.payment == null ? 'Add payment' : 'Edit payment',
      submitLabel: 'Save',
      onSubmit: _submit,
      child: Form(
        key: _form,
        autovalidateMode: _showErrors
            ? AutovalidateMode.onUserInteraction
            : AutovalidateMode.disabled,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextFormField(
              controller: _amount,
              focusNode: _amountFocus,
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
              textInputAction: TextInputAction.next,
              onFieldSubmitted: (_) => _nameFocus.requestFocus(),
              inputFormatters: [
                FilteringTextInputFormatter.allow(RegExp(r'[0-9.]')),
              ],
              style: Theme.of(context).textTheme.headlineMedium,
              decoration: entryEditorField(
                context,
                'Amount',
                hint: '0.00',
                amount: true,
              ),
              validator: (value) => _parseAmount(value ?? '') == null
                  ? 'Enter an amount with up to 2 decimal places'
                  : null,
            ),
            const SizedBox(height: 16),
            TextFormField(
              controller: _name,
              focusNode: _nameFocus,
              maxLength: 80,
              textCapitalization: TextCapitalization.sentences,
              textInputAction: TextInputAction.done,
              decoration: entryEditorField(
                context,
                'Bill name',
                hint: 'e.g. Credit card bill',
              ).copyWith(counterText: ''),
              validator: (value) => value == null || value.trim().isEmpty
                  ? 'Enter a bill name'
                  : null,
            ),
            const SizedBox(height: 12),
            EntryEditorDateTile(
              label: 'Due date',
              value: DateFormat('d MMM yyyy').format(_date),
              onTap: _pickDate,
            ),
          ],
        ),
      ),
    );
  }
}
