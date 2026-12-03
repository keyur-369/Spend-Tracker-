final _amt = RegExp(r'(?:rs\.?|inr|₹)\s?([\d,]+(?:\.\d+)?)', caseSensitive: false);
final _vpa = RegExp(r'([a-zA-Z0-9.\-_]{2,}@[a-zA-Z]{2,})');
final _ref = RegExp(r'(?<!\d)(\d{12})(?!\d)');
final _name = RegExp(
    r'\b(?:to|from|by)\s+(?:vpa\s+)?([A-Za-z][A-Za-z .]{2,30}?)\s+(?:on|ref|upi|\()',
    caseSensitive: false);

/// Parses a bank UPI SMS. Returns null if it is not a UPI debit/credit.
/// Bank formats differ, so tweak the regexes above if your bank is missed.
Map<String, Object?>? parseUpiSms(String body, int dateMs) {
  final b = body.toLowerCase();
  if (!b.contains('upi') && !b.contains('vpa')) return null;
  if (b.contains('fail') || b.contains('declin') || b.contains('reversed')) {
    return null;
  }

  String? type;
  if (b.contains('debited') ||
      RegExp(r'\bsent\b').hasMatch(b) ||
      b.contains('paid to')) {
    type = 'debit';
  } else if (b.contains('credited') || b.contains('received')) {
    type = 'credit';
  }
  if (type == null) return null;

  final amt = _amt.firstMatch(body)?.group(1)?.replaceAll(',', '');
  final ref = _ref.firstMatch(body)?.group(1);
  if (amt == null || ref == null) return null;

  var party = _vpa.firstMatch(body)?.group(1) ??
      _name.firstMatch(body)?.group(1) ??
      'unknown';
  party = party.trim().toLowerCase();

  return {
    'ref': ref,
    'amount': double.parse(amt),
    'type': type,
    'party': party,
    'remark': null,
    'date': dateMs,
  };
}
