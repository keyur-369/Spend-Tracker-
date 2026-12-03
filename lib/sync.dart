import 'package:another_telephony/telephony.dart';
import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart';

import 'db.dart';
import 'sms_parser.dart';
import 'widget_sync.dart';

const _flavorChannel = MethodChannel('spend_tracker/flavor');
const _dartDefineFlavor = String.fromEnvironment('FLAVOR');

/// Returns true when running the `lite` flavor (no SMS permissions).
Future<bool> isLiteFlavor() async {
  if (_dartDefineFlavor.isNotEmpty) {
    return _dartDefineFlavor.toLowerCase() == 'lite';
  }
  try {
    final flavor = await _flavorChannel.invokeMethod<String>('getFlavor');
    return flavor?.toLowerCase() == 'lite';
  } on MissingPluginException {
    return false;
  }
}

final Telephony _telephony = Telephony.instance;
bool _listening = false;

/// Reads old UPI SMS from the inbox into the local DB.
/// Returns false if the SMS permission was denied.
Future<bool> syncSms({bool openSettingsIfPermanentlyDenied = false}) async {
  var status = await Permission.sms.request();
  if (!status.isGranted) {
    if (openSettingsIfPermanentlyDenied && status.isPermanentlyDenied) {
      await openAppSettings();
      status = await Permission.sms.status;
    }
    if (!status.isGranted) return false;
  }

  final msgs = await _telephony.getInboxSms(
    columns: [SmsColumn.BODY, SmsColumn.DATE],
    filter: SmsFilter.where(SmsColumn.BODY).like('%UPI%'),
  );
  for (final m in msgs) {
    final t = parseUpiSms(m.body ?? '', m.date ?? 0);
    if (t != null) await DB.insert(t, updateWidget: false);
  }
  await updateHomeWidget();
  return true;
}

/// Catches new payments live while the app is open.
void listenNew({required void Function() onNew}) {
  if (_listening) return;
  _listening = true;
  _telephony.listenIncomingSms(
    onNewMessage: (SmsMessage m) async {
      final t = parseUpiSms(
        m.body ?? '',
        m.date ?? DateTime.now().millisecondsSinceEpoch,
      );
      if (t != null) {
        await DB.insert(t);
        onNew();
      }
    },
    listenInBackground: false,
  );
}
