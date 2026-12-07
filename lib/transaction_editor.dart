import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import 'accounts.dart';
import 'app_theme.dart';
import 'db.dart' show Rec;
import 'entry_editor_sheet.dart';
import 'messages.dart';
import 'theme_palette.dart';

sealed class TransactionEditorResult {
  const TransactionEditorResult();
}

enum TransactionEditorAction implements TransactionEditorResult {
  transfer,
  tagPayee,
}

class TransactionDraft extends TransactionEditorResult {
  const TransactionDraft({
    required this.amount,
    required this.type,
    required this.remark,
    required this.paymentType,
    required this.date,
    required this.accountId,
  });

  final double amount;
  final String type;
  final String remark;
  final String paymentType;
  final DateTime date;
  final String? accountId;
}

class TransactionEditor extends StatefulWidget {
  const TransactionEditor({
    super.key,
    required this.accounts,
    required this.initialType,
    this.initialAccountId,
    this.existing,
  });

  final List<FinanceAccount> accounts;
  final String initialType;
  final String? initialAccountId;
  final Rec? existing;

  static Future<TransactionEditorResult?> show(
    BuildContext context, {
    required List<FinanceAccount> accounts,
    required String initialType,
    String? initialAccountId,
    Rec? existing,
  }) =>
      EntryEditorSheet.show<TransactionEditorResult>(
        context,
        (_) => TransactionEditor(
          accounts: accounts,
          initialType: initialType,
          initialAccountId: initialAccountId,
          existing: existing,
        ),
      );

  @override
  State<TransactionEditor> createState() => _TransactionEditorState();
}

class _TransactionEditorState extends State<TransactionEditor> {
  final _formKey = GlobalKey<FormState>();
  final _amountFocus = FocusNode();
  final _remarkFocus = FocusNode();
  final _today = DateUtils.dateOnly(DateTime.now());
  late final _amount = TextEditingController(
    text: widget.existing?['amount']?.toString(),
  );
  late final _remark = TextEditingController(
    text: widget.existing?['remark']?.toString(),
  );
  late final DateTime? _originalDate = widget.existing == null
      ? null
      : DateTime.fromMillisecondsSinceEpoch(widget.existing!['date'] as int);
  late var _date = DateUtils.dateOnly(_originalDate ?? _today);
  late var _type = widget.existing?['type'] as String? ?? widget.initialType;
  late final String? _oldParty = widget.existing?['party'] as String?;
  late var _paymentType =
      _oldParty == null || _oldParty == 'cash' ? 'cash' : 'online';
  late final _accounts = widget.accounts
      .where((account) => !account.archived || account.id == _initialAccountId)
      .toList();
  late var _accountId =
      _accounts.any((account) => account.id == _initialAccountId)
          ? _initialAccountId
          : null;
  bool _showErrors = false;

  bool get _editing => widget.existing != null;
  String? get _initialAccountId =>
      widget.existing?['finance_account_id'] as String? ??
      widget.initialAccountId;

  @override
  void dispose() {
    _amount.dispose();
    _remark.dispose();
    _amountFocus.dispose();
    _remarkFocus.dispose();
    super.dispose();
  }

  String? _amountError(String? value) {
    final amount = double.tryParse(value?.trim() ?? '');
    return amount == null || !amount.isFinite || amount <= 0
        ? AppMessages.enterValidAmount
        : null;
  }

  void _submit() {
    if (!_formKey.currentState!.validate()) {
      setState(() => _showErrors = true);
      (_amountError(_amount.text) == null ? _remarkFocus : _amountFocus)
          .requestFocus();
      return;
    }
    final date = DateUtils.isSameDay(_date, _originalDate)
        ? _originalDate!
        : DateUtils.isSameDay(_date, _today)
            ? DateTime.now()
            : _date;
    Navigator.pop(
      context,
      TransactionDraft(
        amount: double.parse(_amount.text.trim()),
        type: _type,
        remark: _remark.text,
        paymentType: _paymentType,
        date: date,
        accountId: _accountId,
      ),
    );
  }

  Future<void> _pickDate() async {
    FocusScope.of(context).unfocus();
    final date = await showDatePicker(
      context: context,
      initialDate: _date,
      firstDate: DateTime(1900),
      lastDate: _date.isAfter(_today) ? _date : _today,
      helpText: 'Entry date',
    );
    if (date != null && mounted) setState(() => _date = date);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final text = theme.textTheme;
    final finance = FinanceColors.of(context);
    final typeColor = _type == 'debit' ? finance.expense : finance.income;
    final typeSurface = Color.alphaBlend(
      typeColor.withValues(alpha: .12),
      colors.surfaceContainerLowest,
    );
    final outline = BorderSide(color: colors.outlineVariant);
    final actions = [
      if (_editing &&
          widget.accounts.where((account) => !account.archived).length >= 2)
        const PopupMenuItem(
          value: TransactionEditorAction.transfer,
          child: Text('Record as transfer'),
        ),
      if (_oldParty != null && _oldParty != 'cash' && _oldParty != 'online')
        const PopupMenuItem(
          value: TransactionEditorAction.tagPayee,
          child: Text('Tag payee'),
        ),
    ];

    Widget choices({
      required String value,
      required List<ButtonSegment<String>> segments,
      required ValueChanged<String> onChanged,
      required bool stack,
      Color? selectedColor,
      Color? selectedSurface,
    }) =>
        SegmentedButton<String>(
          direction: stack ? Axis.vertical : Axis.horizontal,
          expandedInsets: stack ? null : EdgeInsets.zero,
          showSelectedIcon: false,
          style: SegmentedButton.styleFrom(
            shape: const RoundedRectangleBorder(
              borderRadius: entryEditorRadius,
            ),
            side: outline,
            backgroundColor: colors.surfaceContainerLowest,
            foregroundColor: colors.onSurface,
            selectedBackgroundColor:
                selectedSurface ?? colors.secondaryContainer,
            selectedForegroundColor:
                selectedColor ?? colors.onSecondaryContainer,
          ),
          segments: segments,
          selected: {value},
          onSelectionChanged: (selection) => onChanged(selection.single),
        );

    return EntryEditorSheet(
      title: _editing ? 'Edit transaction' : 'Add transaction',
      submitLabel: _editing ? 'Save' : 'Add',
      onSubmit: _submit,
      headerAction: actions.isEmpty
          ? null
          : PopupMenuButton<TransactionEditorAction>(
              tooltip: 'More transaction actions',
              itemBuilder: (_) => actions,
              onSelected: (action) => Navigator.pop(context, action),
            ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final stackOptions = constraints.maxWidth < 260 ||
              MediaQuery.textScalerOf(context).scale(14) > 22;
          return Form(
            key: _formKey,
            autovalidateMode: _showErrors
                ? AutovalidateMode.onUserInteraction
                : AutovalidateMode.disabled,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                choices(
                  value: _type,
                  segments: const [
                    ButtonSegment(
                        value: 'debit',
                        label: Text('Spent'),
                        icon: Icon(Icons.arrow_upward_rounded, size: 16)),
                    ButtonSegment(
                        value: 'credit',
                        label: Text('Received'),
                        icon: Icon(Icons.arrow_downward_rounded, size: 16)),
                  ],
                  onChanged: (type) => setState(() => _type = type),
                  stack: stackOptions,
                  selectedColor: ensureContrast(typeColor, typeSurface),
                  selectedSurface: typeSurface,
                ),
                const SizedBox(height: 20),
                TextFormField(
                  controller: _amount,
                  focusNode: _amountFocus,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  textInputAction: TextInputAction.next,
                  onFieldSubmitted: (_) => _remarkFocus.requestFocus(),
                  style: text.headlineMedium,
                  decoration: entryEditorField(
                    context,
                    'Amount',
                    hint: '0.00',
                    amount: true,
                  ),
                  validator: _amountError,
                ),
                const SizedBox(height: 16),
                TextFormField(
                  controller: _remark,
                  focusNode: _remarkFocus,
                  textInputAction: TextInputAction.done,
                  decoration: entryEditorField(
                    context,
                    'Remark',
                    hint: _type == 'debit' ? 'e.g. Groceries' : 'e.g. Salary',
                  ),
                  validator: (value) =>
                      !_editing && (value?.trim().isEmpty ?? true)
                          ? AppMessages.enterRemark
                          : null,
                ),
                const SizedBox(height: 12),
                EntryEditorDateTile(
                  label: 'Date',
                  value: DateUtils.isSameDay(_date, _today)
                      ? 'Today'
                      : DateFormat.yMMMd().format(_date),
                  onTap: _pickDate,
                ),
                const SizedBox(height: 12),
                Text('Payment type', style: text.labelLarge),
                const SizedBox(height: 4),
                choices(
                  value: _paymentType,
                  segments: const [
                    ButtonSegment(
                        value: 'cash',
                        label: Text('Cash'),
                        icon: Icon(Icons.payments_outlined, size: 16)),
                    ButtonSegment(
                        value: 'online',
                        label: Text('Online'),
                        icon: Icon(Icons.qr_code_rounded, size: 16)),
                  ],
                  onChanged: (paymentType) {
                    FocusScope.of(context).unfocus();
                    setState(() => _paymentType = paymentType);
                  },
                  stack: stackOptions,
                ),
                if (_accounts.isNotEmpty) ...[
                  const SizedBox(height: 16),
                  DropdownButtonFormField<String>(
                    initialValue: _accountId,
                    isExpanded: true,
                    decoration: entryEditorField(context, 'Account (optional)'),
                    items: [
                      const DropdownMenuItem(child: Text('No account')),
                      for (final account in _accounts)
                        DropdownMenuItem(
                          value: account.id,
                          child: Text(account.name,
                              overflow: TextOverflow.ellipsis),
                        ),
                    ],
                    onChanged: (accountId) =>
                        setState(() => _accountId = accountId),
                  ),
                ],
              ],
            ),
          );
        },
      ),
    );
  }
}
