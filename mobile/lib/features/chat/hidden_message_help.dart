import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/app_state.dart';
import '../../l10n/l10n.dart';
import 'safety_number_screen.dart';

/// Review 2026-12-12: "What happened?" under a hidden-message warning. It
/// says why the message is hidden and offers comparing safety numbers. It
/// never offers to show the hidden text.
Future<void> showHiddenMessageHelp(
  BuildContext context,
  AppState state,
  String conversationId,
) async {
  final l10n = context.l10n;
  final conversation =
      state.conversations.where((c) => c.id == conversationId).firstOrNull;
  final compare = await showDialog<bool>(
    context: context,
    builder: (dialog) => AlertDialog(
      title: Text(l10n.chatHiddenWhatHappened),
      content: Text(l10n.chatHiddenWhatHappenedDetail),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(dialog).pop(false),
          child: Text(l10n.commonOk),
        ),
        // Left out where there is no conversation to compare in.
        if (conversation != null)
          FilledButton(
            onPressed: () => Navigator.of(dialog).pop(true),
            child: Text(l10n.chatHoldCompare),
          ),
      ],
    ),
  );
  if (compare != true || conversation == null || !context.mounted) return;
  unawaited(Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) =>
          SafetyNumberScreen(state: state, conversation: conversation),
    ),
  ));
}
