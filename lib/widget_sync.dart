import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:home_widget/home_widget.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app_theme.dart';
import 'db.dart';
import 'messages.dart';

const _widgetProvider = 'com.example.spend_tracker.SpendWidgetProvider';
const _miniWidgetProvider = 'com.example.spend_tracker.SpendMiniWidgetProvider';
const _displayWidgetProvider =
    'com.example.spend_tracker.SpendDisplayWidgetProvider';
const _resizableWidgetProvider =
    'com.example.spend_tracker.SpendResizableWidgetProvider';
const _spendOnlyWidgetProvider =
    'com.example.spend_tracker.SpendOnlyWidgetProvider';
const _receivedOnlyWidgetProvider =
    'com.example.spend_tracker.ReceivedOnlyWidgetProvider';
const _liquidPillWidgetProvider =
    'com.example.spend_tracker.LiquidPillWidgetProvider';
const _liquidCustomWidgetProvider =
    'com.example.spend_tracker.LiquidCustomWidgetProvider';
const _liquidSpentWidgetProvider =
    'com.example.spend_tracker.LiquidSpentWidgetProvider';
const _liquidReceivedWidgetProvider =
    'com.example.spend_tracker.LiquidReceivedWidgetProvider';

final _widgetMoney =
    NumberFormat.currency(locale: 'en_IN', symbol: '₹', decimalDigits: 0);

/// Publishes appearance separately from account data and widget totals.
Future<void> updateHomeWidgetAppearance(AppAppearance appearance) async {
  Map<String, int> colors(Brightness brightness) {
    final theme = appearance.palette.theme(brightness);
    final scheme = theme.colorScheme;
    final finance = theme.extension<FinanceColors>()!;
    return {
      'surface': scheme.surfaceContainerLow.toARGB32(),
      'text': scheme.onSurface.toARGB32(),
      'expense': finance.expense.toARGB32(),
      'income': finance.income.toARGB32(),
      'control': scheme.surfaceContainerHighest.toARGB32(),
      'primary': scheme.primary.toARGB32(),
      'onPrimary': scheme.onPrimary.toARGB32(),
    };
  }

  try {
    final saved = await HomeWidget.saveWidgetData<String>(
      'app_widget_appearance',
      appearance.palette.source == null
          ? null
          : jsonEncode({
              'mode': appearance.mode.name,
              'light': colors(Brightness.light),
              'dark': colors(Brightness.dark),
            }),
    );
    if (saved == true) await _refreshAllWidgetProviders();
  } catch (_) {
    // The widget plugin is unavailable off Android and in widget tests.
  }
}

String _capRemark(String s) {
  if (s.isEmpty || s.contains('@')) return s;
  return s[0].toUpperCase() + s.substring(1);
}

/// Computes the current month's Spent/Received totals and top spending remark,
/// saves them to HomeWidget storage, and triggers an Android widget refresh.
Future<void> updateHomeWidget() async {
  try {
    final prefs = await SharedPreferences.getInstance();
    final hideAmounts = prefs.getBool('app_lock_hide_widget_amounts') ?? false;
    final now = DateTime.now();
    final monthLabel = DateFormat('MMM yyyy').format(now);

    if (hideAmounts) {
      await Future.wait([
        HomeWidget.saveWidgetData<String>('spent', '₹ ••••'),
        HomeWidget.saveWidgetData<String>('received', '₹ ••••'),
        HomeWidget.saveWidgetData<String>(
            'top_remark', AppMessages.lockWidgetHiddenRemark),
        HomeWidget.saveWidgetData<String>('month_label', monthLabel),
      ]);
      await _refreshAllWidgetProviders();
      return;
    }

    final from = DateTime(now.year, now.month).millisecondsSinceEpoch;
    final to = DateTime(now.year, now.month + 1).millisecondsSinceEpoch;

    final totals = await DB.totals(from, to);
    final byRemark = await DB.spendByRemark(from, to);

    final spent = _widgetMoney.format(totals['debit'] ?? 0);
    final received = _widgetMoney.format(totals['credit'] ?? 0);

    var topRemark = 'No expenses yet';
    if (byRemark.isNotEmpty) {
      final top = byRemark.first;
      final name = _capRemark((top['remark'] as String?) ?? '');
      final total = _widgetMoney.format((top['total'] as num?) ?? 0);
      if (name.isNotEmpty) {
        topRemark = '$name $total';
      }
    }

    await Future.wait([
      HomeWidget.saveWidgetData<String>('spent', spent),
      HomeWidget.saveWidgetData<String>('received', received),
      HomeWidget.saveWidgetData<String>('top_remark', topRemark),
      HomeWidget.saveWidgetData<String>('month_label', monthLabel),
    ]);

    await _refreshAllWidgetProviders();
  } catch (_) {
    // Ignore errors in unsupported environments or tests.
  }
}

/// Clears saved widget data on sign-out so the next user sees nothing
/// from the previous account.
Future<void> clearHomeWidget() async {
  try {
    await Future.wait([
      HomeWidget.saveWidgetData<String>('spent', ''),
      HomeWidget.saveWidgetData<String>('received', ''),
      HomeWidget.saveWidgetData<String>('top_remark', ''),
      HomeWidget.saveWidgetData<String>('month_label', ''),
    ]);
    await _refreshAllWidgetProviders();
  } catch (_) {}
}

Future<void> _refreshAllWidgetProviders() => Future.wait([
      HomeWidget.updateWidget(qualifiedAndroidName: _widgetProvider),
      HomeWidget.updateWidget(qualifiedAndroidName: _miniWidgetProvider),
      HomeWidget.updateWidget(qualifiedAndroidName: _displayWidgetProvider),
      HomeWidget.updateWidget(qualifiedAndroidName: _resizableWidgetProvider),
      HomeWidget.updateWidget(qualifiedAndroidName: _spendOnlyWidgetProvider),
      HomeWidget.updateWidget(
          qualifiedAndroidName: _receivedOnlyWidgetProvider),
      HomeWidget.updateWidget(qualifiedAndroidName: _liquidPillWidgetProvider),
      HomeWidget.updateWidget(
          qualifiedAndroidName: _liquidCustomWidgetProvider),
      HomeWidget.updateWidget(qualifiedAndroidName: _liquidSpentWidgetProvider),
      HomeWidget.updateWidget(
          qualifiedAndroidName: _liquidReceivedWidgetProvider),
    ]);
