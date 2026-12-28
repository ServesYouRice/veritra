import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/api_client.dart';
import '../../core/app_state.dart';
import '../../core/errors.dart';
import '../../core/service_account_models.dart';
import '../../l10n/l10n.dart';
import '../../ui/confirm.dart';
import '../../ui/format.dart';
import '../../ui/tokens.dart';
import '../../ui/widgets/empty_state.dart';
import '../../ui/widgets/large_title_bar.dart';
import '../../ui/widgets/refresh_action.dart';
import '../../ui/widgets/section_header.dart';
import '../../ui/widgets/status_pill.dart';
import '../../ui/widgets/tile_group.dart';

/// Bots (M6 service accounts) for owners and admins: create one, see them
/// all, revoke one. Creating gives a one-use setup code for the bot's
/// program, shown once and kept nowhere in the app. A bot is listed only
/// after its program used the code.
class ServiceAccountsScreen extends StatefulWidget {
  const ServiceAccountsScreen({
    required this.state,
    required this.reauthenticate,
    super.key,
  });

  final AppState state;

  /// Asks for the password again and resolves true on success. Creating and
  /// revoking are credential-sensitive: the server answers
  /// `recent_auth_required` when the last proof is too old.
  final Future<bool> Function(BuildContext context) reauthenticate;

  @override
  State<ServiceAccountsScreen> createState() => _ServiceAccountsScreenState();
}

class _ServiceAccountsScreenState extends State<ServiceAccountsScreen> {
  /// The server's rule for a username (`validUsername`).
  static final RegExp _namePattern = RegExp(r'^[A-Za-z0-9_-]{3,32}$');

  final TextEditingController _name = TextEditingController();
  String? _nameError;
  List<ServiceAccount>? _bots;
  String? _loadError;
  // A reload supersedes one still in flight, whose older answer is dropped.
  int _generation = 0;
  bool _busy = false;

  /// Clears a copied setup code from the clipboard. It outlives the dialog
  /// and the screen on purpose: the code cannot be shown again, so closing
  /// them must not take it away before it is pasted.
  Timer? _clipboardTimer;
  static const Duration _clipboardLifetime = Duration(seconds: 90);

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final client = widget.state.api;
    final token = widget.state.session?.token;
    if (client == null || token == null) return;
    final generation = ++_generation;
    try {
      final bots = await client.listServiceAccounts(token);
      if (!mounted || generation != _generation) return;
      setState(() {
        _bots = bots;
        _loadError = null;
      });
    } catch (err) {
      if (!mounted || generation != _generation) return;
      // A failed load is not an empty list: what was loaded stays.
      setState(() => _loadError = describeError(err, context.l10n));
    }
  }

  /// Runs [call], asking for the password and trying once more when the
  /// server wants a fresh proof. Null when the person cancels or the session
  /// ended; other failures are thrown.
  Future<T?> _withRecentAuth<T extends Object>(
    Future<T> Function(ApiClient client, String token) call,
  ) async {
    for (var reauthed = false;; reauthed = true) {
      final client = widget.state.api;
      final token = widget.state.session?.token;
      if (client == null || token == null) return null;
      try {
        return await call(client, token);
      } on ApiException catch (err) {
        if (err.serverCode != 'recent_auth_required' || reauthed) rethrow;
        if (!mounted || !await widget.reauthenticate(context) || !mounted) {
          return null;
        }
      }
    }
  }

  Future<void> _create() async {
    if (_busy) return;
    final l10n = context.l10n;
    final name = _name.text.trim().toLowerCase();
    if (!_namePattern.hasMatch(name)) {
      setState(() => _nameError = l10n.connectUsernameInvalid);
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _nameError = null;
    });
    ServiceEnrollmentCode? code;
    try {
      code = await _withRecentAuth(
        (client, token) => client.createServiceAccount(token, name),
      );
    } catch (err) {
      if (err is ApiException && err.serverCode == 'username_taken') {
        if (mounted) setState(() => _nameError = l10n.botsNameTaken);
      } else {
        _showError(err);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    if (code == null || !mounted) return;
    _name.clear();
    await _showCode(name, code);
    if (mounted) await _load();
  }

  Future<void> _copyCode(String code, String copied) async {
    await Clipboard.setData(ClipboardData(text: code));
    _clipboardTimer?.cancel();
    // Not read first: reading shows a paste notice on iOS.
    _clipboardTimer = Timer(
      _clipboardLifetime,
      () => unawaited(Clipboard.setData(const ClipboardData(text: ''))),
    );
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(copied)));
  }

  /// Shows the setup code, once. Only its button closes the dialog, so a
  /// stray tap or a back gesture does not lose the code.
  Future<void> _showCode(String name, ServiceEnrollmentCode code) =>
      showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (dialogContext) {
          final l10n = dialogContext.l10n;
          final theme = Theme.of(dialogContext);
          return PopScope(
            canPop: false,
            child: AlertDialog(
              scrollable: true,
              title: Text(l10n.botsCodeTitle(name)),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(l10n.botsCodeMessage),
                  const SizedBox(height: BoneSpacing.lg),
                  SelectableText(
                    code.code,
                    key: const Key('bot-setup-code'),
                    style: BoneType.mono.copyWith(
                      fontSize: 15,
                      color: theme.colorScheme.onSurface,
                    ),
                  ),
                  const SizedBox(height: BoneSpacing.sm),
                  Text(
                    l10n.botsCodeExpires(
                      formatDateTime(dialogContext, code.expiresAt.toLocal()),
                    ),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
              actions: <Widget>[
                TextButton.icon(
                  key: const Key('bot-code-copy'),
                  icon: const Icon(Icons.copy_outlined),
                  label: Text(l10n.commonCopy),
                  onPressed: () => _copyCode(code.code, l10n.botsCodeCopied),
                ),
                FilledButton(
                  key: const Key('bot-code-done'),
                  onPressed: () => Navigator.of(dialogContext).pop(),
                  child: Text(l10n.botsCodeDone),
                ),
              ],
            ),
          );
        },
      );

  Future<void> _revoke(ServiceAccount bot) async {
    if (_busy) return;
    final l10n = context.l10n;
    final confirmed = await confirmAction(
      context,
      title: l10n.botsRevokeTitle,
      message: l10n.botsRevokeMessage(bot.username),
      confirmLabel: l10n.botsRevoke,
      destructive: true,
    );
    if (!confirmed || !mounted) return;
    setState(() => _busy = true);
    try {
      // A bot has one device; the server revokes by device.
      for (final device in bot.liveDevices) {
        final done = await _withRecentAuth((client, token) async {
          await client.revokeServiceDevice(token, bot.id, device.id);
          return true;
        });
        if (done == null) break;
        if (!mounted) return;
        // Shown even if the reload below fails.
        setState(() {
          _bots = <ServiceAccount>[
            for (final other in _bots ?? const <ServiceAccount>[])
              other.id == bot.id ? other.withRevoked(device.id) : other,
          ];
        });
      }
    } catch (err) {
      _showError(err);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    // After a failure too: the list then shows what the server really holds.
    if (mounted) await _load();
  }

  void _showError(Object err) {
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(describeError(err, context.l10n))));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    // Leaving while a new code is on its way would lose it for good.
    return PopScope(
      canPop: !_busy,
      child: Scaffold(
        appBar: LargeTitleBar(
          title: l10n.settingsBots,
          actions: <Widget>[RefreshAction(onRefresh: _load)],
        ),
        body: RefreshIndicator(
          onRefresh: _load,
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(
              BoneSpacing.gutter,
              BoneSpacing.sm,
              BoneSpacing.gutter,
              BoneSpacing.xl,
            ),
            children: <Widget>[
              SectionHeader(
                l10n.botsNew,
                padding: const EdgeInsets.only(bottom: BoneSpacing.sm),
              ),
              _createForm(context),
              ..._list(context),
            ],
          ),
        ),
      ),
    );
  }

  Widget _createForm(BuildContext context) {
    final l10n = context.l10n;
    return TileGroup(
      dividerIndent: 0,
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.all(BoneSpacing.lg),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Text(l10n.botsIntro),
              const SizedBox(height: BoneSpacing.lg),
              TextField(
                key: const Key('bot-name'),
                controller: _name,
                enabled: !_busy,
                autocorrect: false,
                enableSuggestions: false,
                onChanged: (_) {
                  if (_nameError != null) setState(() => _nameError = null);
                },
                onSubmitted: (_) => _create(),
                decoration: InputDecoration(
                  labelText: l10n.botsName,
                  errorText: _nameError,
                  errorMaxLines: 3,
                ),
              ),
              const SizedBox(height: BoneSpacing.lg),
              FilledButton.icon(
                key: const Key('bot-create'),
                onPressed: _busy ? null : _create,
                icon: const Icon(Icons.smart_toy_outlined),
                label: Text(l10n.botsCreate),
              ),
            ],
          ),
        ),
      ],
    );
  }

  List<Widget> _list(BuildContext context) {
    final l10n = context.l10n;
    final bots = _bots;
    return <Widget>[
      if (_loadError != null)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: BoneSpacing.lg),
          child: Column(
            children: <Widget>[
              Text(
                _loadError!,
                textAlign: TextAlign.center,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
              const SizedBox(height: BoneSpacing.md),
              OutlinedButton(onPressed: _load, child: Text(l10n.commonRetry)),
            ],
          ),
        )
      else if (bots == null)
        const Padding(
          padding: EdgeInsets.symmetric(vertical: BoneSpacing.xl),
          child: Center(child: CircularProgressIndicator()),
        )
      else if (bots.isEmpty)
        EmptyState(
          icon: Icons.smart_toy_outlined,
          title: l10n.botsEmptyTitle,
          message: l10n.botsEmptyMessage,
        ),
      if (bots != null && bots.isNotEmpty) ...<Widget>[
        SectionHeader(l10n.botsList),
        TileGroup(
          children: <Widget>[for (final bot in bots) _row(context, bot)],
        ),
      ],
    ];
  }

  Widget _row(BuildContext context, ServiceAccount bot) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final created = bot.createdAt == null
        ? null
        : formatDate(context, bot.createdAt!.toLocal());
    final mine = bot.ownerAccountId == widget.state.session?.accountId;
    return ListTile(
      key: ValueKey<String>('bot-${bot.id}'),
      title: Row(
        children: <Widget>[
          Flexible(child: Text('@${bot.username}')),
          if (bot.revoked || bot.suspended) ...<Widget>[
            const SizedBox(width: BoneSpacing.sm),
            StatusPill(
              label: bot.revoked ? l10n.botsRevokedPill : l10n.botsStoppedPill,
              tone: bot.revoked ? StatusTone.neutral : StatusTone.warning,
            ),
          ],
        ],
      ),
      subtitle: Text(
        <String>[
          mine ? l10n.botsAddedByYou : l10n.botsAddedByOther,
          if (created != null) created,
        ].join(' · '),
        style: theme.textTheme.bodySmall?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
        ),
      ),
      trailing: bot.revoked
          ? null
          : TextButton(
              key: ValueKey<String>('bot-revoke-${bot.id}'),
              style: TextButton.styleFrom(
                foregroundColor: theme.colorScheme.error,
              ),
              onPressed: _busy ? null : () => _revoke(bot),
              child: Text(l10n.botsRevoke),
            ),
    );
  }
}
