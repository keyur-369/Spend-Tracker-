import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:permission_handler/permission_handler.dart';

import 'future_payments.dart';

class FuturePaymentsScreen extends StatefulWidget {
  const FuturePaymentsScreen({super.key, required this.owner});

  final String owner;

  @override
  State<FuturePaymentsScreen> createState() => _FuturePaymentsScreenState();
}

enum _PaymentAction { edit, togglePaid, delete }

class _FuturePaymentsScreenState extends State<FuturePaymentsScreen> {
  late final AppLifecycleListener _lifecycle;
  List<FuturePayment>? _payments;
  bool _loadFailed = false;
  bool _notificationsEnabled = false;
  bool _busy = false;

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

  Future<void> _refresh() async {
    try {
      final payments = await FuturePayments.list(widget.owner);
      final enabled = await FuturePayments.notificationsEnabled();
      if (!mounted) return;
      setState(() {
        _payments = payments;
        _notificationsEnabled = enabled;
        _loadFailed = false;
      });
      if (enabled) await FuturePayments.schedule(widget.owner, payments);
    } catch (_) {
      if (mounted) setState(() => _loadFailed = true);
    }
  }

  Future<void> _change(Future<void> Function() change) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await change();
      await _refresh();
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
    final details = await showDialog<_PaymentDetails>(
      context: context,
      builder: (_) => _PaymentDialog(payment: payment),
    );
    if (details == null || !mounted) return;

    await _change(() => FuturePayments.save(
          widget.owner,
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
    switch (action) {
      case _PaymentAction.edit:
        await _edit(payment);
      case _PaymentAction.togglePaid:
        await _change(() => FuturePayments.togglePaid(widget.owner, payment));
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
          await _change(() => FuturePayments.delete(widget.owner, payment));
        }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final payments = _payments;
    final now = DateTime.now();
    final today = DateUtils.dateOnly(now);
    final month = FuturePayment.nextMonth(now);

    return Scaffold(
      appBar: AppBar(title: const Text('Future Payments')),
      floatingActionButton: payments == null || _loadFailed
          ? null
          : FloatingActionButton.extended(
              onPressed: _busy ? null : () => _edit(),
              icon: const Icon(Icons.add),
              label: const Text('Add payment'),
            ),
      body: _loadFailed
          ? Center(
              child: FilledButton(
                onPressed: _refresh,
                child: const Text('Retry loading payments'),
              ),
            )
          : payments == null
              ? const Center(child: CircularProgressIndicator())
              : ListView(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 100),
                  children: [
                    Card(
                      margin: EdgeInsets.zero,
                      color: scheme.primaryContainer,
                      child: Padding(
                        padding: const EdgeInsets.all(20),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Due in ${DateFormat('MMMM yyyy').format(month)}',
                              style: theme.textTheme.titleMedium,
                            ),
                            const SizedBox(height: 4),
                            Text(
                              FuturePayment.formatAmount(
                                  FuturePayment.nextMonthTotal(payments, now)),
                              style: theme.textTheme.headlineLarge,
                            ),
                          ],
                        ),
                      ),
                    ),
                    if (!_notificationsEnabled &&
                        payments.any((payment) => !payment.paid)) ...[
                      const SizedBox(height: 12),
                      ListTile(
                        leading: const Icon(Icons.notifications_outlined),
                        title: const Text('Enable reminders'),
                        subtitle: const Text(
                            'Get notified 3 days before a bill is due.'),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: _enableNotifications,
                      ),
                    ],
                    const SizedBox(height: 16),
                    if (payments.isEmpty)
                      const ListTile(
                        title: Text('No payments planned'),
                        subtitle: Text(
                          'Add a credit card bill or another upcoming payment.',
                        ),
                      )
                    else
                      for (final payment in payments)
                        Card(
                          margin: const EdgeInsets.only(bottom: 8),
                          child: ListTile(
                            leading: Icon(payment.paid
                                ? Icons.check_circle_outline
                                : Icons.receipt_long_outlined),
                            title: Text(payment.name),
                            subtitle: Text(
                              '${FuturePayment.formatAmount(payment.amountPaise)}'
                              ' · ${DateFormat('d MMM yyyy').format(payment.dueDate)}'
                              '${payment.paid ? ' · Paid' : payment.dueDate.isBefore(today) ? ' · Overdue' : ''}',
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
                                  child: Text(payment.paid
                                      ? 'Mark unpaid'
                                      : 'Mark as paid'),
                                ),
                                const PopupMenuItem(
                                  value: _PaymentAction.delete,
                                  child: Text('Delete'),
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

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      scrollable: true,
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
              decoration: const InputDecoration(
                labelText: 'Bill name',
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
              decoration: const InputDecoration(
                labelText: 'Amount',
                prefixText: '₹ ',
              ),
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
