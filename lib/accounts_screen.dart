import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import 'accounts.dart';
import 'app_theme.dart';
import 'dashboard_widgets.dart';
import 'db.dart';

const accountIcons = [
  Icons.payments_outlined,
  Icons.account_balance_outlined,
  Icons.credit_card_outlined,
  Icons.account_balance_wallet_outlined,
  Icons.savings_outlined,
];

Color _accountColor(ColorScheme scheme, int color) => [
      scheme.primary,
      scheme.secondary,
      scheme.tertiary,
      scheme.outline
    ][color.clamp(0, 3)];

class AccountsScreen extends StatefulWidget {
  const AccountsScreen(
      {super.key,
      required this.onChanged,
      required this.onAdd,
      required this.onImport});

  final Future<void> Function() onChanged;
  final Future<void> Function(String) onAdd;
  final Future<void> Function(String) onImport;

  @override
  State<AccountsScreen> createState() => _AccountsScreenState();
}

class _AccountsScreenState extends State<AccountsScreen> {
  late Future<List<FinanceAccount>> _data = FinanceAccounts.list();

  Future<void> _refresh() async {
    if (!mounted) return;
    final data = FinanceAccounts.list();
    setState(() {
      _data = data;
    });
    await widget.onChanged();
  }

  Future<void> _change(Future<bool> result) async {
    if (await result && mounted) await _refresh();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: const CurvedGradientAppBar(
          title: 'Accounts',
          automaticallyImplyLeading: true,
        ),
        body: FutureBuilder<List<FinanceAccount>>(
            future: _data,
            builder: (context, snapshot) {
              if (snapshot.hasError) {
                return Center(
                    child: TextButton.icon(
                        onPressed: () {
                          final data = FinanceAccounts.list();
                          setState(() {
                            _data = data;
                          });
                        },
                        icon: const Icon(Icons.refresh),
                        label: const Text('Could not load accounts. Retry')));
              }
              final accounts = snapshot.data;
              if (accounts == null) {
                return const Center(child: CircularProgressIndicator());
              }
              final active = accounts.where((a) => !a.archived).toList();
              final cash = active
                  .where((a) => !a.isCreditCard)
                  .fold(0, (sum, a) => sum + a.balancePaise);
              final outstanding =
                  active.fold(0, (sum, a) => sum + a.outstandingPaise);
              return RefreshIndicator(
                  onRefresh: _refresh,
                  child: ListView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: EdgeInsets.fromLTRB(
                      12,
                      CurvedGradientAppBar.contentTopSpacing,
                      12,
                      12 + MediaQuery.paddingOf(context).bottom,
                    ),
                    children: [
                      if (accounts.isEmpty)
                        _AccountsEmptyState(
                          onAdd: () => _change(_editAccount(context)),
                        )
                      else ...[
                        DashboardPanel(
                            child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                              const Text('Available across active accounts'),
                              Text(dashboardMoney(cash / 100),
                                  style: Theme.of(context)
                                      .textTheme
                                      .headlineMedium
                                      ?.copyWith(
                                        fontWeight: FontWeight.w700,
                                        fontFeatures: moneyFeatures,
                                      )),
                              const SizedBox(height: 8),
                              Text(
                                  'Credit card outstanding  ${dashboardMoney(outstanding / 100)}'),
                              const SizedBox(height: 4),
                              Text(
                                  'Based on opening balances and recorded transactions',
                                  style: Theme.of(context).textTheme.bodySmall),
                            ])),
                        const SizedBox(height: 10),
                        Wrap(spacing: 8, runSpacing: 4, children: [
                          FilledButton.icon(
                              onPressed: () => _change(_editAccount(context)),
                              icon: const Icon(Icons.add),
                              label: const Text('New account')),
                          if (active.length >= 2)
                            OutlinedButton.icon(
                                onPressed: () => _change(
                                    showTransferEditor(context, accounts)),
                                icon: const Icon(Icons.swap_horiz),
                                label: const Text('Transfer')),
                        ]),
                        for (final a in accounts) ...[
                          const SizedBox(height: 8),
                          AccountCard(
                              account: a,
                              onTap: () => _showAccount(a, accounts)),
                        ],
                      ],
                    ],
                  ));
            }),
      );

  Future<void> _showAccount(
      FinanceAccount account, List<FinanceAccount> accounts) async {
    await Navigator.of(context).push<void>(MaterialPageRoute(
        builder: (_) => _AccountHistory(
              account: account,
              accounts: accounts,
              onAdd: widget.onAdd,
              onImport: widget.onImport,
              onChanged: widget.onChanged,
            )));
    if (mounted) await _refresh();
  }
}

class _AccountsEmptyState extends StatelessWidget {
  const _AccountsEmptyState({required this.onAdd});

  final VoidCallback onAdd;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return DashboardPanel(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          CircleAvatar(
            backgroundColor: colors.primaryContainer,
            foregroundColor: colors.onPrimaryContainer,
            child: const Icon(Icons.account_balance_wallet_outlined),
          ),
          const SizedBox(height: 12),
          Text('No accounts yet', style: theme.textTheme.titleLarge),
          const SizedBox(height: 8),
          Text(
            'Add a bank account, cash account, or credit card to track its balance separately. '
            'You can still record transactions without choosing an account.',
            style: theme.textTheme.bodyMedium?.copyWith(
              color: colors.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 16),
          FilledButton.icon(
            onPressed: onAdd,
            icon: const Icon(Icons.add),
            label: const Text('New account'),
          ),
        ],
      ),
    );
  }
}

class AccountCard extends StatelessWidget {
  const AccountCard({super.key, required this.account, required this.onTap});
  final FinanceAccount account;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final color = _accountColor(scheme, account.color);
    final value = account.isCreditCard && account.balancePaise < 0
        ? account.outstandingPaise
        : account.balancePaise;
    return DashboardPanel(
        padding: EdgeInsets.zero,
        child: ListTile(
          onTap: onTap,
          leading: CircleAvatar(
              backgroundColor: color.withValues(alpha: .14),
              child: Icon(
                  accountIcons[account.icon.clamp(0, accountIcons.length - 1)],
                  color: color)),
          title: Text(account.name,
              style: const TextStyle(fontWeight: FontWeight.w600)),
          subtitle: Text([
            account.type.label,
            if (account.archived) 'Archived',
            if (account.isCreditCard && account.balancePaise < 0) 'Outstanding',
            if (account.isCreditCard && account.balancePaise > 0)
              'Credit balance',
          ].join(' · ')),
          trailing: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 108),
              child: Text(dashboardMoney(value / 100),
                  textAlign: TextAlign.end,
                  style: const TextStyle(
                      fontFeatures: moneyFeatures,
                      fontWeight: FontWeight.w700))),
        ));
  }
}

enum _HistoryAction { edit, archive, add, transfer, import }

class _AccountHistory extends StatefulWidget {
  const _AccountHistory(
      {required this.account,
      required this.accounts,
      required this.onAdd,
      required this.onImport,
      required this.onChanged});
  final FinanceAccount account;
  final List<FinanceAccount> accounts;
  final Future<void> Function(String) onAdd;
  final Future<void> Function(String) onImport;
  final Future<void> Function() onChanged;

  @override
  State<_AccountHistory> createState() => _AccountHistoryState();
}

class _AccountHistoryState extends State<_AccountHistory> {
  late FinanceAccount _account = widget.account;
  late List<FinanceAccount> _accounts = widget.accounts;
  late Future<List<Rec>> _history = FinanceAccounts.history(_account.id);

  Future<void> _refresh() async {
    final accounts = await FinanceAccounts.list();
    if (!mounted) return;
    setState(() {
      _accounts = accounts;
      _account = accounts.firstWhere((a) => a.id == _account.id);
      _history = FinanceAccounts.history(_account.id);
    });
  }

  Future<void> _act(_HistoryAction action) async {
    try {
      switch (action) {
        case _HistoryAction.edit:
          if (!await _editAccount(context, existing: _account)) return;
        case _HistoryAction.archive:
          await FinanceAccounts.setArchived(_account, !_account.archived);
        case _HistoryAction.add:
          await widget.onAdd(_account.id);
        case _HistoryAction.transfer:
          if (!await showTransferEditor(
            context,
            _accounts,
            startingSource: _account.isCreditCard ? null : _account.id,
            startingDestination: _account.isCreditCard ? _account.id : null,
          )) {
            return;
          }
        case _HistoryAction.import:
          await widget.onImport(_account.id);
      }
      if (!mounted) return;
      await widget.onChanged();
      await _refresh();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Could not update the account')));
      }
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: CurvedGradientAppBar(
            title: _account.name,
            automaticallyImplyLeading: true,
            actions: [
              PopupMenuButton<_HistoryAction>(
                  tooltip: 'Account actions',
                  onSelected: _act,
                  itemBuilder: (_) => [
                        const PopupMenuItem(
                            value: _HistoryAction.edit,
                            child: Text('Edit account')),
                        PopupMenuItem(
                            value: _HistoryAction.archive,
                            child: Text(_account.archived
                                ? 'Unarchive'
                                : 'Archive account')),
                        if (!_account.archived) ...[
                          const PopupMenuItem(
                              value: _HistoryAction.add,
                              child: Text('Add transaction')),
                          if (_accounts.where((a) => !a.archived).length >= 2)
                            PopupMenuItem(
                                value: _HistoryAction.transfer,
                                child: Text(_account.isCreditCard
                                    ? 'Record repayment'
                                    : 'Transfer')),
                          const PopupMenuItem(
                              value: _HistoryAction.import,
                              child: Text('Import bank statement PDF')),
                        ],
                      ]),
            ]),
        body: FutureBuilder<List<Rec>>(
            future: _history,
            builder: (context, snapshot) {
              if (snapshot.hasError) {
                return Center(
                    child: TextButton(
                        onPressed: _refresh,
                        child: const Text('Could not load history. Retry')));
              }
              final entries = snapshot.data;
              if (entries == null) {
                return const Center(child: CircularProgressIndicator());
              }
              final names = {for (final a in _accounts) a.id: a.name};
              return ListView.builder(
                  padding: EdgeInsets.fromLTRB(
                    12,
                    CurvedGradientAppBar.contentTopSpacing,
                    12,
                    12 + MediaQuery.paddingOf(context).bottom,
                  ),
                  itemCount: entries.isEmpty ? 2 : entries.length + 1,
                  itemBuilder: (_, i) {
                    if (i == 0) {
                      return Padding(
                          padding: const EdgeInsets.only(bottom: 12),
                          child: AccountCard(
                              account: _account,
                              onTap: () => _act(_HistoryAction.edit)));
                    }
                    if (entries.isEmpty) {
                      return const Padding(
                          padding: EdgeInsets.all(10),
                          child: Text('No account transactions'));
                    }
                    return Padding(
                        padding: const EdgeInsets.only(bottom: 4),
                        child: TransactionRow(
                            row: entries[i - 1],
                            accountNames: names,
                            perspective: _account.id));
                  });
            }),
      );
}

Future<bool> _editAccount(BuildContext context,
    {FinanceAccount? existing}) async {
  final form = GlobalKey<FormState>();
  var name = existing?.name ?? '';
  var type = existing?.type ?? FinanceAccountType.cash;
  var icon = existing?.icon ?? 0;
  var color = existing?.color ?? 0;
  var opening = ((existing?.openingPaise ?? 0) /
          (type == FinanceAccountType.creditCard ? -100 : 100))
      .toStringAsFixed(2);
  var busy = false;
  String? error;
  final result = await showDialog<bool>(
      context: context,
      builder: (dialog) => StatefulBuilder(
            builder: (context, update) {
              final scheme = Theme.of(context).colorScheme;
              return AlertDialog(
                scrollable: true,
                title: Text(existing == null ? 'New account' : 'Edit account'),
                content: Form(
                    key: form,
                    child: Column(mainAxisSize: MainAxisSize.min, children: [
                      TextFormField(
                          initialValue: name,
                          decoration:
                              const InputDecoration(labelText: 'Account name'),
                          maxLength: 100,
                          onChanged: (value) => name = value,
                          validator: (value) =>
                              value == null || value.trim().isEmpty
                                  ? 'Enter an account name'
                                  : null),
                      DropdownButtonFormField<FinanceAccountType>(
                          isExpanded: true,
                          initialValue: type,
                          decoration: const InputDecoration(labelText: 'Type'),
                          onChanged: busy
                              ? null
                              : (value) {
                                  if (value != null) {
                                    update(() {
                                      type = value;
                                      icon = value.index;
                                    });
                                  }
                                },
                          items: [
                            for (final value in FinanceAccountType.values)
                              DropdownMenuItem(
                                  value: value, child: Text(value.label))
                          ]),
                      TextFormField(
                          initialValue: opening,
                          onChanged: (value) => opening = value,
                          keyboardType: const TextInputType.numberWithOptions(
                              decimal: true, signed: true),
                          decoration: InputDecoration(
                              labelText: type == FinanceAccountType.creditCard
                                  ? 'Opening amount owed'
                                  : 'Opening balance',
                              prefixText: '₹ '),
                          validator: (text) => _paise(text ?? '') == null
                              ? 'Enter a valid amount (up to two decimals)'
                              : null),
                      const SizedBox(height: 12),
                      Align(
                          alignment: AlignmentDirectional.centerStart,
                          child: Text('Icon',
                              style: Theme.of(context).textTheme.labelLarge)),
                      Wrap(children: [
                        for (var i = 0; i < accountIcons.length; i++)
                          IconButton(
                              isSelected: icon == i,
                              tooltip: FinanceAccountType.values[i].label,
                              selectedIcon:
                                  Icon(accountIcons[i], color: scheme.primary),
                              icon: Icon(accountIcons[i]),
                              onPressed:
                                  busy ? null : () => update(() => icon = i)),
                      ]),
                      Align(
                          alignment: AlignmentDirectional.centerStart,
                          child: Text('Colour',
                              style: Theme.of(context).textTheme.labelLarge)),
                      Wrap(children: [
                        for (var i = 0; i < 4; i++)
                          IconButton(
                              tooltip: [
                                'Primary',
                                'Secondary',
                                'Accent',
                                'Neutral'
                              ][i],
                              isSelected: color == i,
                              icon: Icon(Icons.circle_outlined,
                                  color: _accountColor(scheme, i)),
                              selectedIcon: Icon(Icons.check_circle,
                                  color: _accountColor(scheme, i)),
                              onPressed:
                                  busy ? null : () => update(() => color = i)),
                      ]),
                      if (error != null)
                        Text(error!, style: TextStyle(color: scheme.error)),
                    ])),
                actions: [
                  TextButton(
                      onPressed: busy ? null : () => Navigator.pop(dialog),
                      child: const Text('Cancel')),
                  FilledButton(
                      onPressed: busy
                          ? null
                          : () async {
                              if (!form.currentState!.validate()) return;
                              update(() => busy = true);
                              try {
                                await FinanceAccounts.save(
                                    existing: existing,
                                    name: name,
                                    type: type,
                                    openingPaise: _paise(opening)! *
                                        (type == FinanceAccountType.creditCard
                                            ? -1
                                            : 1),
                                    icon: icon,
                                    color: color);
                                if (dialog.mounted) Navigator.pop(dialog, true);
                              } catch (_) {
                                if (dialog.mounted) {
                                  update(() {
                                    busy = false;
                                    error = 'Could not save the account';
                                  });
                                }
                              }
                            },
                      child: const Text('Save')),
                ],
              );
            },
          ));
  return result == true;
}

int? _paise(String amount) {
  final trimmed = amount.trim();
  if (!RegExp(r'^-?\d{1,10}(\.\d{1,2})?$').hasMatch(trimmed)) return null;
  return (double.parse(trimmed) * 100).round();
}

Future<bool> showTransferEditor(
  BuildContext context,
  List<FinanceAccount> accounts, {
  Rec? existing,
  String? startingSource,
  String? startingDestination,
}) async {
  final editedAccount = existing?['finance_account_id'] as String?;
  var source =
      (existing?['type'] == 'credit' ? null : editedAccount) ?? startingSource;
  var destination = (existing?['type'] == 'credit'
          ? editedAccount
          : existing?['transfer_account_id'] as String?) ??
      startingDestination;
  final choices = accounts
      .where((a) => !a.archived || a.id == source || a.id == destination)
      .toList();
  if (choices.length < 2) {
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Create two accounts to record a transfer')));
    return false;
  }
  if (!choices.any((a) => a.id == source)) source = null;
  if (!choices.any((a) => a.id == destination)) destination = null;
  var amount =
      existing == null ? '' : (existing['amount'] as num).toStringAsFixed(2);
  var date = existing == null
      ? DateTime.now()
      : DateTime.fromMillisecondsSinceEpoch(existing['date'] as int);
  var busy = false;
  String? error;
  final result = await showDialog<bool>(
      context: context,
      builder: (dialog) => StatefulBuilder(
            builder: (context, update) {
              DropdownButtonFormField<String> picker(String label,
                      String? selection, ValueChanged<String?> onChange) =>
                  DropdownButtonFormField<String>(
                      initialValue: selection,
                      isExpanded: true,
                      onChanged: busy ? null : onChange,
                      decoration: InputDecoration(labelText: label),
                      items: [
                        for (final a in choices)
                          DropdownMenuItem(
                              value: a.id,
                              child: Text(a.name,
                                  overflow: TextOverflow.ellipsis)),
                      ]);
              final repayment =
                  choices.any((a) => a.id == destination && a.isCreditCard);
              return AlertDialog(
                scrollable: true,
                title: Text(
                    repayment ? 'Credit card repayment' : 'Transfer money'),
                content: Column(mainAxisSize: MainAxisSize.min, children: [
                  picker('From account', source,
                      (id) => update(() => source = id)),
                  picker('To account', destination,
                      (id) => update(() => destination = id)),
                  TextFormField(
                      initialValue: amount,
                      onChanged: (value) => amount = value,
                      decoration: const InputDecoration(
                          labelText: 'Amount', prefixText: '₹ '),
                      keyboardType:
                          const TextInputType.numberWithOptions(decimal: true)),
                  ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(DateFormat.yMMMd().format(date)),
                      trailing: const Icon(Icons.calendar_today_outlined),
                      onTap: busy
                          ? null
                          : () async {
                              final next = await showDatePicker(
                                  context: context,
                                  firstDate: DateTime(1900),
                                  lastDate: DateTime.now().isBefore(date)
                                      ? date
                                      : DateTime.now(),
                                  initialDate: date);
                              if (next != null && dialog.mounted) {
                                update(() => date = next);
                              }
                            }),
                  if (error != null)
                    Text(error!,
                        style: TextStyle(
                            color: FinanceColors.of(context).expense)),
                ]),
                actions: [
                  TextButton(
                      onPressed: busy ? null : () => Navigator.pop(dialog),
                      child: const Text('Cancel')),
                  FilledButton(
                      onPressed: busy
                          ? null
                          : () async {
                              final value = _paise(amount);
                              if (source == null ||
                                  destination == null ||
                                  source == destination ||
                                  value == null ||
                                  value <= 0) {
                                update(() => error =
                                    'Choose two different accounts and enter a positive amount');
                                return;
                              }
                              update(() => busy = true);
                              try {
                                await FinanceAccounts.transfer(
                                    reference: existing?['ref'] as String?,
                                    source: source!,
                                    destination: destination!,
                                    amountPaise: value,
                                    date: date);
                                if (dialog.mounted) Navigator.pop(dialog, true);
                              } catch (_) {
                                if (dialog.mounted) {
                                  update(() {
                                    busy = false;
                                    error = 'Could not save the transfer';
                                  });
                                }
                              }
                            },
                      child: const Text('Save')),
                ],
              );
            },
          ));
  return result == true;
}
