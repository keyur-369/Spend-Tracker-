import 'package:flutter/material.dart';

Future<String?> confirmExistingAccountPassword(
    BuildContext context, String email) {
  var password = '';
  return showDialog<String>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      scrollable: true,
      title: const Text('Link Google sign-in'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
              'Enter the Spend Tracker password for $email to link Google to your existing account.'),
          const SizedBox(height: 16),
          TextField(
            autofocus: true,
            obscureText: true,
            textInputAction: TextInputAction.done,
            decoration:
                const InputDecoration(labelText: 'Spend Tracker password'),
            onChanged: (value) => password = value,
            onSubmitted: (value) {
              if (value.isNotEmpty) Navigator.pop(dialogContext, value);
            },
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialogContext),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () {
            if (password.isNotEmpty) Navigator.pop(dialogContext, password);
          },
          child: const Text('Link Google'),
        ),
      ],
    ),
  );
}
