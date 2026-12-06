import 'package:file_picker/file_picker.dart';
import 'package:intl/intl.dart';
import 'package:syncfusion_flutter_pdf/pdf.dart';

import 'app_lock_service.dart';

import 'db.dart';
import 'firebase_session.dart';
import 'messages.dart';

class PdfImportException implements Exception {
  const PdfImportException(this.message);
  final String message;

  @override
  String toString() => message;
}

final _dateStart = RegExp(
  r'^(?:(\d{1,2}[/-]\d{1,2}[/-]\d{2,4})|(\d{1,2}[\s-][A-Za-z]{3}[\s-]\d{2,4})|(\d{4}-\d{2}-\d{2}))\b',
);
final _dateOnlyLine = RegExp(
  r'^(?:(\d{1,2}[/-]\d{1,2}[/-]\d{2,4})|(\d{1,2}[\s-][A-Za-z]{3}[\s-]\d{2,4})|(\d{4}-\d{2}-\d{2}))$',
);
final _vpaRe = RegExp(r'([a-zA-Z0-9.\-_]{2,}@[a-zA-Z]{2,})');
final _refRe = RegExp(r'(?<!\d)(\d{12})(?!\d)');
final _amtRe = RegExp(
  r'(?:rs\.?|inr|₹)?\s*(\d{1,3}(?:,\d{2,3})*\.\d{1,2}|\d+\.\d{1,2})(?:\s*(cr|dr))?',
  caseSensitive: false,
);
final _yesUpiRe = RegExp(
  r'UPI/\s*(\d{12})\s*/\s*From:\s*([^/\r\n]+?)\s*/\s*To:\s*([^/\r\n]+?)\s*/\s*(.+)',
  caseSensitive: false,
);
final _inwOutRe = RegExp(r'\b[A-Za-z0-9]{10,}(INW|OUT)\b');

const _dateFormats = [
  'dd/MM/yyyy',
  'dd-MM-yyyy',
  'dd/MM/yy',
  'dd-MM-yy',
  'dd MMM yyyy',
  'dd-MMM-yyyy',
  'dd MMM yy',
  'dd-MMM-yy',
  'yyyy-MM-dd',
];

const _genericNotes = {'upi', 'pay', 'na', 'n/a', '-'};

class PdfImportResult {
  const PdfImportResult({
    required this.parsed,
    required this.added,
    required this.mergedSelf,
    this.linked = 0,
    required this.skippedDuplicates,
    required this.latestDateMs,
    this.cancelled = false,
  });

  final int parsed;
  final int added;
  final int mergedSelf;
  final int linked;
  final int skippedDuplicates;
  final int? latestDateMs;
  final bool cancelled;

  bool get isAllDuplicates =>
      parsed > 0 &&
      added == 0 &&
      mergedSelf == 0 &&
      linked == 0 &&
      skippedDuplicates > 0;
}

/// Lets the user pick a bank statement PDF, extracts text (supporting
/// password-protected PDFs with retry on wrong password), parses transactions,
/// and inserts them into [DB].
Future<PdfImportResult> importStatementPdf({
  required Future<String?> Function({bool wrongPassword, int wrongAttempts})
      askPassword,
  void Function(bool parsing)? onParsingStateChanged,
  String? financeAccountId,
}) async {
  final owner = FirebaseSession.uid;
  AppLockService.skipNextLock = true;
  final files = await FilePicker.pickFiles(
    type: FileType.custom,
    allowedExtensions: ['pdf'],
  );
  if (files.isEmpty) {
    return const PdfImportResult(
      parsed: 0,
      added: 0,
      mergedSelf: 0,
      skippedDuplicates: 0,
      latestDateMs: null,
      cancelled: true,
    );
  }

  final file = files.single;
  final bytes = await file.readAsBytes();
  if (bytes.isEmpty ||
      !String.fromCharCodes(bytes.take(1024)).contains('%PDF')) {
    throw const PdfImportException(AppMessages.pdfCorrupted);
  }

  PdfDocument? doc;
  try {
    doc = PdfDocument(inputBytes: bytes);
  } catch (e) {
    final msg = e.toString().toLowerCase();
    if (!msg.contains('password') && !msg.contains('encrypt')) {
      throw const PdfImportException(AppMessages.pdfCorrupted);
    }
    var wrongPassword = false;
    var wrongAttempts = 0;
    while (doc == null) {
      final password = await askPassword(
        wrongPassword: wrongPassword,
        wrongAttempts: wrongAttempts,
      );
      if (password == null) {
        return const PdfImportResult(
          parsed: 0,
          added: 0,
          mergedSelf: 0,
          skippedDuplicates: 0,
          latestDateMs: null,
          cancelled: true,
        );
      }
      try {
        doc = PdfDocument(inputBytes: bytes, password: password);
      } catch (_) {
        wrongPassword = true;
        wrongAttempts++;
      }
    }
  }

  onParsingStateChanged?.call(true);
  try {
    final buffer = StringBuffer();
    try {
      final extractor = PdfTextExtractor(doc);
      for (var i = 0; i < doc.pages.count; i++) {
        buffer
            .writeln(extractor.extractText(startPageIndex: i, endPageIndex: i));
      }
    } finally {
      doc.dispose();
    }

    final rawText = buffer.toString();
    final meta = extractStatementMeta(rawText, fileName: file.name);
    final parsed = parseStatementDetails(rawText, bankLabel: meta.bankName);

    int? latest;
    double? firstOpening;
    double? lastClosing;
    var added = 0;
    var mergedSelf = 0;
    var linked = 0;
    var skippedDuplicates = 0;

    for (final item in parsed.rows) {
      final rec = Map<String, Object?>.from(item.record)
        ..['account_key'] = meta.accountKey;
      if (financeAccountId != null) {
        rec['finance_account_id'] = financeAccountId;
      }
      final status = await DB.insertFromPdf(rec,
          bankLabel: meta.bankName, expectedOwner: owner);
      switch (status) {
        case PdfTxnStatus.added:
          added++;
        case PdfTxnStatus.mergedSelf:
          mergedSelf++;
        case PdfTxnStatus.linked:
          linked++;
        case PdfTxnStatus.duplicate:
          skippedDuplicates++;
      }
      final d = item.record['date'] as int;
      if (latest == null || d > latest) latest = d;
      if (firstOpening == null && item.balance != null) {
        final amt = item.record['amount'] as double;
        final type = item.record['type'] as String;
        firstOpening =
            type == 'credit' ? item.balance! - amt : item.balance! + amt;
      }
      if (item.balance != null) {
        lastClosing = item.balance;
      }
    }

    if (latest != null && firstOpening != null && lastClosing != null) {
      final dt = DateTime.fromMillisecondsSinceEpoch(latest);
      final monthKey = DateTime(dt.year, dt.month).millisecondsSinceEpoch;
      await DB.saveBankBalance(
        expectedOwner: owner,
        accountKey: meta.accountKey,
        month: monthKey,
        bankName: meta.bankName,
        opening: firstOpening,
        closing: lastClosing,
      );
    }

    return PdfImportResult(
      parsed: parsed.rows.length,
      added: added,
      mergedSelf: mergedSelf,
      linked: linked,
      skippedDuplicates: skippedDuplicates,
      latestDateMs: latest,
    );
  } on PdfImportException {
    rethrow;
  } catch (_) {
    throw const PdfImportException(AppMessages.pdfCorrupted);
  } finally {
    onParsingStateChanged?.call(false);
  }
}

class StatementMeta {
  const StatementMeta({required this.accountKey, required this.bankName});
  final String accountKey;
  final String bankName;
}

const _ifscBanks = {
  'YESB': 'YES Bank',
  'HDFC': 'HDFC Bank',
  'SBIN': 'SBI',
  'ICIC': 'ICICI Bank',
  'UTIB': 'Axis Bank',
  'KKBK': 'Kotak Bank',
  'BARB': 'Bank of Baroda',
  'PUNB': 'PNB',
  'CNRB': 'Canara Bank',
  'UBIN': 'Union Bank',
  'IDFB': 'IDFC First',
  'INDB': 'IndusInd Bank',
  'FDRL': 'Federal Bank',
};

const _vpaBanks = {
  'oksbi': 'SBI',
  'sbi': 'SBI',
  'okicici': 'ICICI',
  'icici': 'ICICI',
  'okaxis': 'Axis/YES',
  'axisbank': 'Axis',
  'okhdfcbank': 'HDFC',
  'hdfcbank': 'HDFC',
  'kotakbank': 'Kotak',
  'ybl': 'PhonePe',
  'ibl': 'PhonePe',
  'pty': 'Paytm',
  'ptys': 'Paytm',
};

StatementMeta extractStatementMeta(String text, {String fileName = ''}) {
  String? bank;
  final ifsc = RegExp(r'IFSC\s*(?:Code)?\s*[:\-]?\s*([A-Z]{4})0[A-Z0-9]{6}',
          caseSensitive: false)
      .firstMatch(text)
      ?.group(1)
      ?.toUpperCase();
  if (ifsc != null) {
    bank = _ifscBanks[ifsc] ?? ifsc;
  }
  if (bank == null) {
    final upper = text.toUpperCase();
    for (final entry in _ifscBanks.values) {
      if (upper.contains(entry.toUpperCase())) {
        bank = entry;
        break;
      }
    }
  }
  bank ??=
      fileName.replaceAll(RegExp(r'\.pdf$', caseSensitive: false), '').trim();
  if (bank.isEmpty) bank = 'Bank';

  final acct = RegExp(
    r'(?:statement of account|account\s*(?:number|no\.?))\s*[:\-]?\s*\n?\s*([X\d]{6,18})',
    caseSensitive: false,
  ).firstMatch(text)?.group(1);

  final last4 =
      acct != null && acct.length >= 4 ? acct.substring(acct.length - 4) : '';
  final label = last4.isNotEmpty ? '$bank ••$last4' : bank;
  final key = '${bank.toLowerCase().replaceAll(RegExp(r'\s+'), '_')}_$last4';
  return StatementMeta(accountKey: key, bankName: label);
}

bool _isHeaderOrFooter(String line) {
  final l = line.toLowerCase();
  return l.startsWith('statement of account') ||
      l.startsWith('transaction details for') ||
      l.startsWith('primary holder:') ||
      l.startsWith('primary account holder') ||
      l.startsWith('a/c opening date:') ||
      l.startsWith('account variant') ||
      l.startsWith('nominee details:') ||
      l.startsWith('account status:') ||
      l.startsWith("joint holder's") ||
      l.startsWith('transaction date') ||
      l.startsWith('value date') ||
      l.startsWith('cheque no/') ||
      l == 'description' ||
      l == 'withdrawals' ||
      l == 'deposits' ||
      l == 'running' ||
      l == 'balance' ||
      l.startsWith('mobile no.') ||
      l.startsWith('email') ||
      l.startsWith('cust id') ||
      l.startsWith('customer id:') ||
      l.startsWith('your branch details:') ||
      l.startsWith('ifsc code') ||
      l.startsWith('micr code') ||
      RegExp(r'^page \d+ of \d+$').hasMatch(l);
}

class ParsedStatement {
  const ParsedStatement(this.rows);
  final List<ParsedRow> rows;
}

/// Parses extracted bank statement text into transaction records for [DB.insert].
List<Rec> parseStatementText(String text, {String bankLabel = 'Bank'}) =>
    parseStatementDetails(text, bankLabel: bankLabel)
        .rows
        .map((e) => e.record)
        .toList();

ParsedStatement parseStatementDetails(String text,
    {String bankLabel = 'Bank'}) {
  final rows = <String>[];
  final hasTableHeader = text.contains('Transaction Date');
  var inHeader = hasTableHeader;
  var inFooter = false;

  for (final raw in text.split(RegExp(r'\r?\n'))) {
    final line = raw.trim();
    if (line.isEmpty) continue;

    if (RegExp(r'^page \d+ of \d+$', caseSensitive: false).hasMatch(line)) {
      inFooter = false;
      if (hasTableHeader) inHeader = true;
      continue;
    }
    if (line.startsWith('Your Branch Details:') ||
        line.startsWith('Customer Id:') ||
        line.startsWith('Mobile No.')) {
      inFooter = true;
      continue;
    }
    if (hasTableHeader && line.toLowerCase() == 'balance') {
      inHeader = false;
      continue;
    }
    if (_isHeaderOrFooter(line)) {
      if (line.startsWith('Transaction details for')) inFooter = false;
      continue;
    }
    if (inFooter || inHeader) continue;

    if (_dateStart.hasMatch(line)) {
      // Bank statements with separate Transaction Date + Value Date columns
      // emit two date-only lines at the start of each row.
      if (rows.isNotEmpty &&
          _dateOnlyLine.hasMatch(line) &&
          !_amtRe.hasMatch(rows.last)) {
        continue;
      }
      rows.add(line);
    } else if (rows.isNotEmpty) {
      rows[rows.length - 1] = '${rows.last} $line';
    }
  }

  final results = <ParsedRow>[];
  double? prevBalance;
  for (final row in rows) {
    final parsed = _parseRow(row, prevBalance, bankLabel: bankLabel);
    if (parsed != null) {
      results.add(parsed);
      if (parsed.balance != null) prevBalance = parsed.balance;
    }
  }
  return ParsedStatement(results);
}

class ParsedRow {
  const ParsedRow(this.record, this.balance);
  final Rec record;
  final double? balance;
}

String _vpaBaseHandle(String vpa) {
  final user = vpa.split('@').first.toLowerCase();
  return user.replaceFirst(RegExp(r'-\d+$'), '');
}

String _vpaBankName(String vpa) {
  final parts = vpa.split('@');
  if (parts.length < 2) return vpa;
  final domain = parts[1].toLowerCase();
  return _vpaBanks[domain] ?? domain;
}

ParsedRow? _parseRow(String row, double? prevBalance,
    {required String bankLabel}) {
  final dateMatch = _dateStart.firstMatch(row);
  if (dateMatch == null) return null;

  final dateStr = dateMatch.group(0)!;
  final date = _parseDate(dateStr);
  if (date == null) return null;

  final rest = row.substring(dateMatch.end).trim();
  if (rest.isEmpty) return null;

  final amtMatches = _amtRe.allMatches(rest).toList();
  if (amtMatches.isEmpty) return null;

  // When 2+ decimal amounts appear, the last one is the running balance and
  // the preceding one is the transaction amount.
  double? balance;
  final RegExpMatch chosen;
  if (amtMatches.length >= 2) {
    chosen = amtMatches[amtMatches.length - 2];
    balance = double.tryParse(amtMatches.last.group(1)!.replaceAll(',', ''));
  } else {
    chosen = amtMatches.last;
  }

  final amount = double.tryParse(chosen.group(1)!.replaceAll(',', ''));
  if (amount == null || amount <= 0) return null;

  var type = _detectType(
    rest,
    chosen.group(2),
    amount: amount,
    balance: balance,
    prevBalance: prevBalance,
  );
  if (type == null) return null;

  // Strip trailing amounts from narration before extracting party/note.
  final narration = rest.substring(0, chosen.start).trim();
  final yesMatch = _yesUpiRe.firstMatch(narration);

  String party;
  String? remark;
  String? upiRef;

  if (yesMatch != null) {
    upiRef = yesMatch.group(1);
    final fromVpa = yesMatch.group(2)!.trim().toLowerCase();
    final toVpa = yesMatch.group(3)!.trim().toLowerCase();
    final note = yesMatch.group(4)!.trim();

    final fromHandle = _vpaBaseHandle(fromVpa);
    final toHandle = _vpaBaseHandle(toVpa);
    if (fromHandle.length >= 4 && fromHandle == toHandle && fromVpa != toVpa) {
      type = 'self';
      final fromBank = _vpaBankName(fromVpa);
      final toBank = _vpaBankName(toVpa);
      party = '$fromBank → $toBank';
      remark = 'self transfer';
    } else {
      party = type == 'debit' ? toVpa : fromVpa;
      final cleanNote = note.replaceAll(RegExp(r'\s+'), ' ').trim();
      if (cleanNote.isNotEmpty &&
          !_genericNotes.contains(cleanNote.toLowerCase())) {
        remark = cleanNote.toLowerCase();
      }
    }
  } else {
    party = _extractParty(narration);
    upiRef = _refRe.firstMatch(narration)?.group(1);
  }

  final dateMs = date.millisecondsSinceEpoch;
  final ref = upiRef ??
      'pdf-$dateMs-${amount.toStringAsFixed(2)}-${party.hashCode.abs()}';

  return ParsedRow({
    'ref': ref,
    'amount': amount,
    'type': type,
    'party': party,
    'remark': remark,
    'date': dateMs,
  }, balance);
}

DateTime? _parseDate(String raw) {
  final normalized = raw.replaceAll(RegExp(r'\s+'), ' ').trim();
  for (final fmt in _dateFormats) {
    try {
      return DateFormat(fmt, 'en_US').parseStrict(normalized);
    } catch (_) {}
  }
  return null;
}

String? _detectType(
  String text,
  String? amountSuffix, {
  required double amount,
  double? balance,
  double? prevBalance,
}) {
  if (balance != null && prevBalance != null) {
    final diff = balance - prevBalance;
    if ((diff - amount).abs() < 0.05) return 'credit';
    if ((diff + amount).abs() < 0.05) return 'debit';
  }

  final inwOut = _inwOutRe.firstMatch(text)?.group(1)?.toUpperCase();
  if (inwOut == 'INW') return 'credit';
  if (inwOut == 'OUT') return 'debit';

  final suffix = amountSuffix?.toLowerCase();
  if (suffix == 'cr') return 'credit';
  if (suffix == 'dr') return 'debit';

  final lower = text.toLowerCase();
  final hasCredit = RegExp(
    r'\b(cr|credit|credited|deposit|received|refund|by\s+transfer)\b|/cr/',
  ).hasMatch(lower);
  final hasDebit = RegExp(
    r'\b(dr|debit|debited|withdrawal|paid|sent|purchase|to\s+transfer)\b|/dr/',
  ).hasMatch(lower);

  if (hasCredit && !hasDebit) return 'credit';
  if (hasDebit && !hasCredit) return 'debit';
  return 'debit';
}

String _extractParty(String text) {
  final vpa = _vpaRe.firstMatch(text)?.group(1);
  if (vpa != null) return vpa.trim().toLowerCase();

  var cleaned = text
      .replaceAll(_amtRe, ' ')
      .replaceAll(_refRe, ' ')
      .replaceAll(
          RegExp(r'\b(cr|dr|upi|imps|neft|rtgs)\b', caseSensitive: false), ' ')
      .replaceAll(RegExp(r'[^A-Za-z0-9@.\- ]'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim()
      .toLowerCase();

  if (cleaned.isEmpty) return 'bank statement';
  if (cleaned.length > 36) cleaned = cleaned.substring(0, 36).trim();
  return cleaned;
}
