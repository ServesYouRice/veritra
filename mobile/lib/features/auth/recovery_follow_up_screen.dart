import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';

import '../../core/app_state.dart';
import '../../l10n/l10n.dart';
import '../../ui/tokens.dart';
import '../settings/k1_restore_screen.dart';
import '../settings/reauth_dialog.dart';
import '../settings/recovery_key_screen.dart';

/// The forced steps after a recovery, before any chat opens (design, client
/// flow step 6): replace the recovery key, then the password. Both may be
/// known to someone else. The old key stays valid until the new one is
/// saved, so stopping halfway never locks the user out.
///
/// U23, Back: only the recovery key step goes back, to the restore step,
/// and only while no new key is saved or shown
/// ([AccountRecoveryActions.canGoBackToRecoveryRestore]). The restore step
/// has no Back: before it, the recovery itself finished and cannot be
/// undone (its own restore screen has the usual Back). The password step
/// has no Back either: it comes after the new key was saved on the server
/// and wiped here, so it can never be shown again, and going back could
/// only mean replacing it once more.
class RecoveryFollowUpScreen extends StatelessWidget {
  const RecoveryFollowUpScreen({required this.state, super.key});

  final AppState state;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: state,
      builder: (context, _) {
        final l10n = context.l10n;
        final step = state.recoveryFollowUp;
        final (number, total) = recoveryFollowUpPosition(step,
            restoreOffered: state.recoveryFollowUpIncludesRestore);
        return Scaffold(
          appBar: AppBar(
            automaticallyImplyLeading: false,
            title: Text(l10n.recoveryFollowUpTitle),
          ),
          body: SafeArea(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                // U23: where the user is in the forced steps.
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    BoneSpacing.xl,
                    BoneSpacing.md,
                    BoneSpacing.xl,
                    0,
                  ),
                  child: Semantics(
                    header: true,
                    child: Text(
                      l10n.recoveryFollowUpStepOf(number, total),
                      key: const ValueKey<String>('follow-up-step'),
                      style: Theme.of(context).textTheme.labelLarge?.copyWith(
                            color: Theme.of(context).colorScheme.primary,
                          ),
                    ),
                  ),
                ),
                Expanded(
                  child: switch (step) {
                    RecoveryFollowUpStep.restore => _RestoreStep(state: state),
                    RecoveryFollowUpStep.password => _NewPasswordStep(
                        state: state,
                      ),
                    // Review 2026-12-12: replacing the key is signed by
                    // this device, which an interrupted recovery left off
                    // its list. The old key puts it on first.
                    _ when state.recoveryListNeedsRetype =>
                      _RetypeStep(state: state),
                    _ => RecoveryKeySetup(
                        state: state,
                        intro: l10n.recoveryFollowUpKeyDetail,
                        onSaved: () {},
                        onBack: state.canGoBackToRecoveryRestore
                            ? () => unawaited(state.backToRecoveryRestoreStep())
                            : null,
                      ),
                  },
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// The follow-up [step]'s number and the number of steps: three when this
/// follow-up has the history restore step
/// ([AccountRecoveryActions.recoveryFollowUpIncludesRestore]), else two.
(int, int) recoveryFollowUpPosition(RecoveryFollowUpStep? step,
    {required bool restoreOffered}) {
  final total = restoreOffered || step == RecoveryFollowUpStep.restore ? 3 : 2;
  return switch (step) {
    RecoveryFollowUpStep.restore => (1, total),
    RecoveryFollowUpStep.password => (total, total),
    _ => (total - 1, total),
  };
}

/// K1-4: bring the history back from the lost devices' backups before the
/// recovery key is replaced. Skipping is allowed, with a warning.
class _RestoreStep extends StatelessWidget {
  const _RestoreStep({required this.state});

  final AppState state;

  Future<void> _skip(BuildContext context) async {
    final l10n = context.l10n;
    final sure = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        content: Text(l10n.recoveryFollowUpRestoreSkipWarning),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(dialog).pop(false),
            child: Text(l10n.commonCancel),
          ),
          FilledButton(
            key: const ValueKey<String>('follow-up-restore-skip-confirm'),
            onPressed: () => Navigator.of(dialog).pop(true),
            child: Text(l10n.recoveryFollowUpRestoreSkip),
          ),
        ],
      ),
    );
    if (sure == true) await state.finishRecoveryRestoreStep();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return ListView(
      padding: const EdgeInsets.all(BoneSpacing.xl),
      children: <Widget>[
        Text(
          l10n.recoveryFollowUpRestoreDetail,
          style: Theme.of(context).textTheme.bodyLarge,
        ),
        const SizedBox(height: BoneSpacing.xl),
        FilledButton(
          key: const ValueKey<String>('follow-up-restore'),
          onPressed: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => K1RestoreScreen(
                state: state,
                onRestored: () => state.finishRecoveryRestoreStep(),
              ),
            ),
          ),
          child: Text(l10n.k1RestoreOpen),
        ),
        const SizedBox(height: BoneSpacing.md),
        TextButton(
          key: const ValueKey<String>('follow-up-restore-skip'),
          onPressed: () => _skip(context),
          child: Text(l10n.recoveryFollowUpRestoreSkip),
        ),
      ],
    );
  }
}

/// The recovery key typed again, when the held one was used up before this
/// device got on its list (an interrupted recovery). Nothing typed is kept.
class _RetypeStep extends StatefulWidget {
  const _RetypeStep({required this.state});

  final AppState state;

  @override
  State<_RetypeStep> createState() => _RetypeStepState();
}

class _RetypeStepState extends State<_RetypeStep> {
  final _key = TextEditingController();
  bool _working = false;

  @override
  void dispose() {
    _key.clear();
    _key.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final typed = _key.text;
    if (_working || typed.trim().isEmpty) return;
    setState(() => _working = true);
    try {
      final ok = await widget.state.finishRecoveryWithTypedKey(typed);
      if (!mounted) return;
      final message = ok
          ? context.l10n.recoveryRetypeDone
          : widget.state.errorFor(Ops.recoveryKey);
      if (ok) _key.clear();
      if (message != null) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(message)));
      }
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final text = Theme.of(context).textTheme;
    return ListView(
      padding: const EdgeInsets.all(BoneSpacing.xl),
      children: <Widget>[
        Text(l10n.settingsRecoveryRetype, style: text.titleMedium),
        const SizedBox(height: BoneSpacing.sm),
        Text(l10n.settingsRecoveryRetypeDetail, style: text.bodyLarge),
        const SizedBox(height: BoneSpacing.lg),
        TextField(
          key: const ValueKey<String>('follow-up-retype-key'),
          controller: _key,
          autocorrect: false,
          enableSuggestions: false,
          enableIMEPersonalizedLearning: false,
          onSubmitted: (_) => _submit(),
          decoration: InputDecoration(labelText: l10n.recoveryKeyField),
        ),
        const SizedBox(height: BoneSpacing.xl),
        FilledButton(
          key: const ValueKey<String>('follow-up-retype'),
          onPressed: _working ? null : _submit,
          child: Text(l10n.commonContinue),
        ),
        // U23: Back to the restore step, as the key step offers it.
        if (widget.state.canGoBackToRecoveryRestore) ...<Widget>[
          const SizedBox(height: BoneSpacing.md),
          TextButton.icon(
            key: const ValueKey<String>('follow-up-back'),
            onPressed: _working
                ? null
                : () => unawaited(widget.state.backToRecoveryRestoreStep()),
            icon: const Icon(Icons.arrow_back),
            label: Text(MaterialLocalizations.of(context).backButtonTooltip),
          ),
        ],
      ],
    );
  }
}

class _NewPasswordStep extends StatefulWidget {
  const _NewPasswordStep({required this.state});

  final AppState state;

  @override
  State<_NewPasswordStep> createState() => _NewPasswordStepState();
}

class _NewPasswordStepState extends State<_NewPasswordStep> {
  final _formKey = GlobalKey<FormState>();
  final _password = TextEditingController();
  final _confirmation = TextEditingController();
  bool _working = false;
  bool _shown = false;

  @override
  void dispose() {
    _password.clear();
    _password.dispose();
    _confirmation.clear();
    _confirmation.dispose();
    super.dispose();
  }

  String? _validate(String? value) {
    final l10n = context.l10n;
    final raw = value ?? '';
    if (raw.isEmpty) return l10n.settingsPasswordRequired;
    final bytes = utf8.encode(raw).length;
    if (bytes < 12) return l10n.settingsPasswordTooShort;
    if (bytes > 72) return l10n.settingsPasswordTooLong;
    return null;
  }

  Future<void> _submit() async {
    if (_working || !(_formKey.currentState?.validate() ?? false)) return;
    setState(() => _working = true);
    try {
      // The password change needs recent authentication, which completion
      // never grants.
      if (!await confirmPasswordForRecentAuth(context, widget.state)) return;
      await widget.state.changePassword(_password.text);
      if (!mounted) return;
      final error = widget.state.error;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(error ?? context.l10n.settingsPasswordChanged)),
      );
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Form(
      key: _formKey,
      child: ListView(
        padding: const EdgeInsets.all(BoneSpacing.xl),
        children: <Widget>[
          Text(
            l10n.recoveryFollowUpPasswordDetail,
            style: Theme.of(context).textTheme.bodyLarge,
          ),
          const SizedBox(height: BoneSpacing.lg),
          TextFormField(
            controller: _password,
            obscureText: !_shown,
            autofillHints: const <String>[AutofillHints.newPassword],
            validator: _validate,
            decoration: InputDecoration(
              labelText: l10n.settingsNewPassword,
              helperText: l10n.settingsNewPasswordHelper,
              // One toggle shows both fields.
              suffixIcon: SecretRevealButton(
                shown: _shown,
                onPressed: () => setState(() => _shown = !_shown),
              ),
            ),
          ),
          const SizedBox(height: BoneSpacing.md),
          TextFormField(
            controller: _confirmation,
            obscureText: !_shown,
            validator: (value) => (value ?? '') != _password.text
                ? l10n.settingsPasswordsMismatch
                : null,
            decoration: InputDecoration(
              labelText: l10n.settingsConfirmNewPassword,
            ),
          ),
          const SizedBox(height: BoneSpacing.xl),
          FilledButton(
            onPressed: _working ? null : _submit,
            child: Text(l10n.settingsChangePassword),
          ),
        ],
      ),
    );
  }
}
