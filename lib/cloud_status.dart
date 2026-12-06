import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import 'supabase_backup.dart';

String _label(CloudPhase phase) => switch (phase) {
      CloudPhase.waiting => 'Waiting for cloud sync',
      CloudPhase.syncing => 'Synchronizing',
      CloudPhase.offline => 'Offline mode',
      CloudPhase.pending => 'Pending changes',
      CloudPhase.failed => 'Synchronization failed',
      CloudPhase.synced => 'All data synced',
    };

IconData _icon(CloudPhase phase) => switch (phase) {
      CloudPhase.waiting => Icons.cloud_outlined,
      CloudPhase.syncing => Icons.cloud_sync_outlined,
      CloudPhase.offline => Icons.cloud_off_outlined,
      CloudPhase.pending => Icons.cloud_upload_outlined,
      CloudPhase.failed => Icons.error_outline,
      CloudPhase.synced => Icons.cloud_done_outlined,
    };

class CloudStatusButton extends StatelessWidget {
  const CloudStatusButton(
      {super.key, required this.onPressed, this.foregroundColor});
  final VoidCallback onPressed;
  final Color? foregroundColor;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<CloudSnapshot>(
        valueListenable: SupabaseBackup.status,
        builder: (context, state, _) => IconButton(
          tooltip: _label(state.phase),
          onPressed: onPressed,
          color: foregroundColor ??
              (state.phase == CloudPhase.failed
                  ? Theme.of(context).colorScheme.error
                  : Theme.of(context).colorScheme.primary),
          icon: Icon(_icon(state.phase)),
        ),
      );
}

void showCloudStatus(BuildContext context) => showDialog<void>(
      context: context,
      builder: (dialog) => ValueListenableBuilder<CloudSnapshot>(
        valueListenable: SupabaseBackup.status,
        builder: (context, state, _) => AlertDialog(
          icon: Icon(_icon(state.phase)),
          title: Text(_label(state.phase)),
          content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Pending transactions: ${state.transactions}'),
                Text('Total pending changes: ${state.pending}'),
                const SizedBox(height: 8),
                Text(state.lastSynced == null
                    ? 'No successful sync recorded on this device'
                    : 'Last successful sync: ${DateFormat.yMMMd().add_jm().format(state.lastSynced!)}'),
                if (state.needsAccountMigration)
                  const Padding(
                      padding: EdgeInsets.only(top: 8),
                      child: Text(
                          'Account changes are saved on this device. Cloud sync for accounts requires a server update.')),
              ]),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(dialog),
                child: const Text('Close')),
            FilledButton(
                onPressed:
                    state.phase == CloudPhase.syncing || !SupabaseBackup.enabled
                        ? null
                        : SupabaseBackup.retry,
                child: Text(
                    state.phase == CloudPhase.failed ? 'Retry' : 'Sync now')),
          ],
        ),
      ),
    );
