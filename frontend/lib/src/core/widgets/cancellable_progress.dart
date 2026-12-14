import 'dart:async';

import 'package:flutter/material.dart';

/// Shows a modal [title] with a progress bar while [task] runs, and a Cancel
/// button that calls [onCancel]. Completes with [task]'s result or error (a
/// cancelled engine call fails with a cancelled `FfiException`).
Future<T> showCancellableProgress<T>(
  BuildContext context, {
  required String title,
  required Future<T> task,
  required Future<void> Function() onCancel,
}) async {
  final navigator = Navigator.of(context, rootNavigator: true);
  var open = true;
  unawaited(
    showDialog<void>(
      context: context,
      useRootNavigator: true,
      barrierDismissible: false,
      builder: (_) =>
          _CancellableProgressDialog(title: title, onCancel: onCancel),
    ).whenComplete(() => open = false),
  );
  try {
    return await task;
  } finally {
    if (open && navigator.mounted) navigator.pop();
  }
}

class _CancellableProgressDialog extends StatefulWidget {
  const _CancellableProgressDialog({
    required this.title,
    required this.onCancel,
  });

  final String title;
  final Future<void> Function() onCancel;

  @override
  State<_CancellableProgressDialog> createState() =>
      _CancellableProgressDialogState();
}

class _CancellableProgressDialogState
    extends State<_CancellableProgressDialog> {
  bool _cancelling = false;

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: const LinearProgressIndicator(),
      actions: [
        TextButton(
          onPressed: _cancelling
              ? null
              : () {
                  setState(() => _cancelling = true);
                  unawaited(widget.onCancel());
                },
          child: Text(_cancelling ? 'Cancelling…' : 'Cancel'),
        ),
      ],
    );
  }
}
