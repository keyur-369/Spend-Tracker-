import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:permission_handler/permission_handler.dart';

import 'app_theme.dart';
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
    final details = await showDialog<_PaymentDetails>(
      context: context,
      builder: (_) => _PaymentDialog(payment: payment),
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
                              16, 8, 16, widget.embedded ? 24 : 100),
                          children: [
                            _PaymentSummary(
                              month: month,
                              totalPaise:
                                  FuturePayment.nextMonthTotal(payments, now),
                            ),
                            if (!_notificationsEnabled &&
                                payments.any((payment) => !payment.paid)) ...[
                              const SizedBox(height: 12),
                              Card(
                                margin: EdgeInsets.zero,
                                elevation: 0,
                                color: scheme.primaryContainer
                                    .withValues(alpha: 0.5),
                                child: ListTile(
                                  leading: Icon(
                                    Icons.notifications_outlined,
                                    color: scheme.primary,
                                  ),
                                  title: const Text('Enable reminders'),
                                  subtitle: const Text(
                                    'Get notified 3 days before a bill is due.',
                                  ),
                                  trailing:
                                      const Icon(Icons.chevron_right_rounded),
                                  onTap: _enableNotifications,
                                ),
                              ),
                            ],
                            const SizedBox(height: 20),
                            if (payments.isEmpty)
                              _emptyPayments(context)
                            else ...[
                              Padding(
                                padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
                                child: Text(
                                  'Scheduled payments',
                                  style: Theme.of(context).textTheme.titleSmall,
                                ),
                              ),
                              for (final payment in payments)
                                _paymentRow(payment, today),
                            ],
                          ],
                        ),
                      ),
                    ),
    );
  }

  Widget _emptyPayments(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Card(
      margin: EdgeInsets.zero,
      elevation: 0,
      color: scheme.surfaceContainerLow,
      shape: _paymentCardShape(scheme),
      child: Padding(
        padding: EdgeInsets.symmetric(
            horizontal: 16, vertical: cardDimension(context, 16)),
        child: Column(
          children: [
            CircleAvatar(
              backgroundColor: scheme.primaryContainer,
              foregroundColor: scheme.onPrimaryContainer,
              child: const Icon(Icons.event_note_outlined),
            ),
            const SizedBox(height: 12),
            Text(
              'No payments planned',
              style: theme.textTheme.titleMedium,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 4),
            Text(
              'Add a credit card bill or another upcoming payment.',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }

  Widget _paymentRow(FuturePayment payment, DateTime today) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final overdue = !payment.paid && payment.dueDate.isBefore(today);
    final status = payment.paid
        ? 'Paid'
        : overdue
            ? 'Overdue'
            : null;
    final statusColor = overdue ? scheme.error : scheme.primary;

    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      elevation: 0,
      color: scheme.surfaceContainerLow,
      shape: _paymentCardShape(scheme),
      clipBehavior: Clip.antiAlias,
      child: ListTile(
        contentPadding: EdgeInsets.symmetric(
            horizontal: 10, vertical: cardDimension(context, 4)),
        leading: CircleAvatar(
          backgroundColor:
              overdue ? scheme.errorContainer : scheme.primaryContainer,
          foregroundColor:
              overdue ? scheme.onErrorContainer : scheme.onPrimaryContainer,
          child: Icon(
            payment.paid
                ? Icons.check_circle_outline
                : Icons.receipt_long_outlined,
            size: 20,
          ),
        ),
        title: Text(
          payment.name,
          style:
              theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600),
        ),
        subtitle: Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Due ${DateFormat('d MMM yyyy').format(payment.dueDate)}',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 4),
              Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 8,
                runSpacing: 4,
                children: [
                  Text(
                    FuturePayment.formatAmount(payment.amountPaise),
                    style: theme.textTheme.titleSmall?.copyWith(
                      color: scheme.onSurface,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                  if (status != null)
                    DecoratedBox(
                      decoration: BoxDecoration(
                        color: statusColor.withValues(alpha: 0.10),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 8, vertical: 2),
                        child: Text(
                          status,
                          style: theme.textTheme.labelSmall
                              ?.copyWith(color: statusColor),
                        ),
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
        onTap: _busy ? null : () => _edit(payment),
        trailing: PopupMenuButton<_PaymentAction>(
          tooltip: 'Payment actions',
          enabled: !_busy,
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
      ),
    );
  }

  RoundedRectangleBorder _paymentCardShape(ColorScheme scheme) =>
      RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.4)),
      );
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

class _PaymentDialog extends StatefulWidget {
  const _PaymentDialog({this.payment});

  final FuturePayment? payment;

  @override
  State<_PaymentDialog> createState() => _PaymentDialogState();
}

class _PaymentDialogState extends State<_PaymentDialog> {
  final _form = GlobalKey<FormState>();
  late final TextEditingController _name;
  late final TextEditingController _amount;
  late DateTime _date;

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
    );
    if (date != null && mounted) setState(() => _date = date);
  }

  InputDecoration _fieldDecoration(String label) => InputDecoration(
        labelText: label,
        filled: true,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide.none,
        ),
      );

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      scrollable: true,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      title: Text(widget.payment == null ? 'Add payment' : 'Edit payment'),
      content: Form(
        key: _form,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextFormField(
              controller: _name,
              maxLength: 80,
              textCapitalization: TextCapitalization.sentences,
              textInputAction: TextInputAction.next,
              decoration: _fieldDecoration('Bill name').copyWith(
                hintText: 'Credit card bill',
                counterText: '',
              ),
              validator: (value) => value == null || value.trim().isEmpty
                  ? 'Enter a bill name'
                  : null,
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _amount,
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
              inputFormatters: [
                FilteringTextInputFormatter.allow(RegExp(r'[0-9.]')),
              ],
              decoration: _fieldDecoration('Amount').copyWith(prefixText: '₹ '),
              validator: (value) => _parseAmount(value ?? '') == null
                  ? 'Enter an amount with up to 2 decimal places'
                  : null,
            ),
            const SizedBox(height: 16),
            OutlinedButton.icon(
              onPressed: _pickDate,
              icon: const Icon(Icons.event_outlined),
              label: Text('Due ${DateFormat('d MMM yyyy').format(_date)}'),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () {
            if (!_form.currentState!.validate()) return;
            Navigator.pop(context, (
              name: _name.text.trim(),
              amountPaise: _parseAmount(_amount.text)!,
              dueDate: _date,
            ));
          },
          child: const Text('Save'),
        ),
      ],
    );
  }
}
