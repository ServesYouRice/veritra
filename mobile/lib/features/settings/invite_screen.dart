import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../core/account_invite_link.dart';
import '../../core/app_state.dart';
import '../../core/models.dart';
import '../../l10n/l10n.dart';
import '../../ui/confirm.dart';
import '../../ui/format.dart';
import '../../ui/tokens.dart';
import '../../ui/widgets/empty_state.dart';
import '../../ui/widgets/large_title_bar.dart';
import '../../ui/widgets/section_header.dart';
import '../../ui/widgets/status_pill.dart';
import '../../ui/widgets/tile_group.dart';
import '../../ui/widgets/refresh_action.dart';

/// Mint invite codes for the invite-only registration flow. Invites the
/// account has created are listed from the server (`GET /invites`). The
/// server keeps only a hash of each code, so a code shows only where this
/// device kept it when it created the invite; others can be turned off but
/// not shared again.
class InviteScreen extends StatefulWidget {
  const InviteScreen({required this.state, this.now, super.key});

  final AppState state;

  /// The clock for "expires in ...", for tests; the device clock when null.
  final DateTime? now;

  @override
  State<InviteScreen> createState() => _InviteScreenState();
}

class _InviteScreenState extends State<InviteScreen> {
  /// The narrowest a dropdown here reads well at normal text size.
  static const double _minFieldWidth = 140;

  int maxUses = 1;
  int? expiresInDays = 7;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: widget.state,
      builder: (context, _) {
        final l10n = context.l10n;
        final invites = widget.state.invites;
        return Scaffold(
          appBar: LargeTitleBar(
            title: l10n.settingsInvites,
            actions: <Widget>[
              RefreshAction(onRefresh: widget.state.refreshInvites),
            ],
          ),
          body: RefreshIndicator(
            onRefresh: widget.state.refreshInvites,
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
                  l10n.inviteCreateSection,
                  padding: const EdgeInsets.only(bottom: BoneSpacing.sm),
                ),
                TileGroup(
                  dividerIndent: 0,
                  children: <Widget>[
                    Padding(
                      padding: const EdgeInsets.all(BoneSpacing.lg),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: <Widget>[
                          // Review 2026-12-12: side by side only while
                          // both fit; at large text they stack.
                          LayoutBuilder(
                            builder: (context, constraints) {
                              final uses = _Labelled(
                                label: l10n.inviteMaxUses,
                                child: DropdownButtonFormField<int>(
                                  isExpanded: true,
                                  initialValue: maxUses,
                                  items: <DropdownMenuItem<int>>[
                                    for (final count in const <int>[
                                      1,
                                      5,
                                      10,
                                      25,
                                    ])
                                      DropdownMenuItem(
                                        value: count,
                                        child: Text(
                                          l10n.inviteMaxUsesOption(count),
                                        ),
                                      ),
                                  ],
                                  onChanged: (value) =>
                                      setState(() => maxUses = value ?? 1),
                                ),
                              );
                              final expires = _Labelled(
                                label: l10n.inviteExpires,
                                child: DropdownButtonFormField<int?>(
                                  isExpanded: true,
                                  initialValue: expiresInDays,
                                  items: <DropdownMenuItem<int?>>[
                                    for (final days in const <int>[1, 7, 30])
                                      DropdownMenuItem(
                                        value: days,
                                        child: Text(l10n.durationDays(days)),
                                      ),
                                  ],
                                  onChanged: (value) =>
                                      setState(() => expiresInDays = value),
                                ),
                              );
                              final scale =
                                  MediaQuery.textScalerOf(context).scale(1);
                              if (constraints.maxWidth <
                                  2 * _minFieldWidth * scale) {
                                return Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: <Widget>[
                                    uses,
                                    const SizedBox(height: BoneSpacing.md),
                                    expires,
                                  ],
                                );
                              }
                              return Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: <Widget>[
                                  Expanded(child: uses),
                                  const SizedBox(width: BoneSpacing.md),
                                  Expanded(child: expires),
                                ],
                              );
                            },
                          ),
                          const SizedBox(height: BoneSpacing.lg),
                          FilledButton.icon(
                            onPressed: widget.state.busy
                                ? null
                                : () => _create(context),
                            icon: const Icon(Icons.card_giftcard_outlined),
                            label: Text(l10n.inviteCreate),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: BoneSpacing.sm),
                if (invites.isEmpty)
                  // Spinner until the first fetch resolves, then the empty
                  // state — otherwise "No invites yet" flashes during load.
                  // A listing that failed is not an empty list.
                  widget.state.invitesLoaded && widget.state.invitesLoadFailed
                      ? Padding(
                          padding: const EdgeInsets.symmetric(vertical: 32),
                          child: Column(
                            children: <Widget>[
                              Text(
                                l10n.inviteLoadFailed,
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  color: Theme.of(context).colorScheme.error,
                                ),
                              ),
                              const SizedBox(height: BoneSpacing.md),
                              OutlinedButton(
                                onPressed: widget.state.refreshInvites,
                                child: Text(l10n.commonRetry),
                              ),
                            ],
                          ),
                        )
                      : widget.state.invitesLoaded
                          ? EmptyState(
                              icon: Icons.card_giftcard_outlined,
                              title: l10n.inviteEmptyTitle,
                              message: l10n.inviteEmptyMessage,
                            )
                          : const Padding(
                              padding: EdgeInsets.symmetric(vertical: 32),
                              child: Center(child: CircularProgressIndicator()),
                            )
                else ...<Widget>[
                  SectionHeader(l10n.inviteYourInvites),
                  TileGroup(
                    children: <Widget>[
                      for (final invite in invites)
                        _InviteRow(
                          invite: invite,
                          link: _linkFor(invite),
                          now: widget.now,
                          onRevoke: () => _confirmRevoke(context, invite),
                        ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        );
      },
    );
  }

  /// U21: the invitation as one link (server and code), when the session's
  /// server and the code can make one.
  AccountInviteLink? _linkFor(Invite invite) {
    final origin = widget.state.session?.baseUrl;
    if (origin == null) return null;
    return AccountInviteLink.forInvite(origin: origin, code: invite.code);
  }

  Future<void> _confirmRevoke(BuildContext context, Invite invite) async {
    final confirmed = await confirmAction(
      context,
      title: context.l10n.inviteRevokeTitle,
      message: context.l10n.inviteRevokeMessage,
      confirmLabel: context.l10n.inviteTurnOff,
      destructive: true,
    );
    if (!confirmed) return;
    await widget.state.revokeInvite(invite.id);
    if (!context.mounted) return;
    // The action clears the shared error when it starts and sets it when it
    // fails, so an error here belongs to this revoke, not an earlier one.
    final error = widget.state.error;
    if (error != null) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(error)));
    }
  }

  Future<void> _create(BuildContext context) async {
    final days = expiresInDays;
    final invite = await widget.state.createInvite(
      maxUses: maxUses,
      expiresAt: days == null ? null : DateTime.now().add(Duration(days: days)),
    );
    if (!context.mounted) {
      return;
    }
    if (invite == null && widget.state.error != null) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(widget.state.error!)));
    }
  }
}

/// A form control with the same `micro` label treatment the connect screen
/// uses, so the two forms in the app read as one system.
class _Labelled extends StatelessWidget {
  const _Labelled({required this.label, required this.child});

  final String label;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.only(
            left: BoneSpacing.xs,
            bottom: BoneSpacing.sm,
          ),
          child: Text(label.toUpperCase(), style: theme.textTheme.labelSmall),
        ),
        child,
      ],
    );
  }
}

class _InviteRow extends StatelessWidget {
  const _InviteRow({
    required this.invite,
    required this.link,
    required this.onRevoke,
    this.now,
  });

  final Invite invite;
  final AccountInviteLink? link;
  final VoidCallback onRevoke;

  /// The clock, for tests; the device clock when null.
  final DateTime? now;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final expires = invite.expiresAt;
    final exhausted = invite.maxUses > 0 && invite.uses >= invite.maxUses;
    // The server keeps only a hash of the code, so the code is here only
    // when this device created the invite and kept it. Without it the row
    // cannot be shared again and offers only "Turn off"; it never shows a
    // made-up code.
    final hasCode = invite.code.isNotEmpty;
    return ListTile(
      // U34: the row's main action shares the invitation as one link.
      onTap: link == null
          ? null
          : () {
              Clipboard.setData(ClipboardData(text: link!.url));
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(content: Text(context.l10n.inviteLinkCopied)),
              );
            },
      leading: const Icon(Icons.confirmation_number_outlined),
      title: Row(
        children: <Widget>[
          Flexible(
            child: hasCode
                ? SelectableText(
                    invite.code,
                    style: BoneType.mono.copyWith(
                      fontSize: 15,
                      letterSpacing: 1.2,
                      color: theme.colorScheme.onSurface,
                    ),
                  )
                : Text(context.l10n.inviteCannotReshare),
          ),
          const SizedBox(width: BoneSpacing.sm),
          // Uses are the fact that decides whether the code still works, so
          // they get the pill rather than a clause in the joined subtitle.
          StatusPill(
            // U34: "3 of 5 used", not "3/5".
            label: invite.maxUses > 0
                ? context.l10n.inviteUsedOf(invite.uses, invite.maxUses)
                : context.l10n.inviteUsedUnlimited(invite.uses),
            tone: exhausted ? StatusTone.warning : StatusTone.neutral,
            uppercase: false,
          ),
        ],
      ),
      subtitle: Text(
        _expiryInWords(context, expires),
        style: theme.textTheme.bodySmall?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
        ),
      ),
      trailing: MenuAnchor(
        builder: (context, controller, _) => IconButton(
          tooltip: context.l10n.inviteActions,
          icon: const Icon(Icons.more_vert),
          onPressed: () =>
              controller.isOpen ? controller.close() : controller.open(),
        ),
        menuChildren: <Widget>[
          if (link case final link?) ...<Widget>[
            MenuItemButton(
              key: const ValueKey<String>('invite-copy-link'),
              leadingIcon: const Icon(Icons.link),
              onPressed: () {
                Clipboard.setData(ClipboardData(text: link.url));
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: Text(context.l10n.inviteLinkCopied)),
                );
              },
              child: Text(context.l10n.inviteCopyLink),
            ),
            MenuItemButton(
              key: const ValueKey<String>('invite-show-qr'),
              leadingIcon: const Icon(Icons.qr_code_2),
              onPressed: () => _showQr(context, link),
              child: Text(context.l10n.inviteShowQr),
            ),
          ],
          if (hasCode)
            MenuItemButton(
              leadingIcon: const Icon(Icons.copy_outlined),
              onPressed: () {
                Clipboard.setData(ClipboardData(text: invite.code));
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: Text(context.l10n.inviteCodeCopied)),
                );
              },
              child: Text(context.l10n.inviteCopyCode),
            ),
          MenuItemButton(
            key: const ValueKey<String>('invite-turn-off'),
            leadingIcon: const Icon(Icons.block_outlined),
            onPressed: onRevoke,
            child: Text(context.l10n.inviteTurnOff),
          ),
        ],
      ),
    );
  }

  /// "Expires in 6 days 23 hours", "Expires in 40 minutes" or "Never
  /// expires": the time left, not a calendar date to subtract from.
  String _expiryInWords(BuildContext context, DateTime? expires) {
    final l10n = context.l10n;
    if (expires == null) return l10n.inviteNeverExpires;
    final left = expires.difference(now ?? DateTime.now());
    if (left <= Duration.zero) return l10n.inviteExpired;
    return l10n.inviteExpiresIn(timeLeftInWords(l10n, left));
  }

  /// The link as a QR code, for the joiner's "Scan QR code" (U21).
  Future<void> _showQr(BuildContext context, AccountInviteLink link) {
    return showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(context.l10n.inviteQrTitle),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Semantics(
              label: context.l10n.inviteQrTitle,
              child: Container(
                // QR codes need a light, uniform quiet zone to scan reliably,
                // independent of app theme.
                padding: const EdgeInsets.all(BoneSpacing.md),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(BoneRadii.md),
                ),
                child: SizedBox.square(
                  dimension: 220,
                  child: QrImageView(
                    data: link.url,
                    version: QrVersions.auto,
                    size: 220,
                  ),
                ),
              ),
            ),
            const SizedBox(height: BoneSpacing.md),
            Text(context.l10n.inviteQrHint, textAlign: TextAlign.center),
          ],
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: Text(context.l10n.commonOk),
          ),
        ],
      ),
    );
  }
}
