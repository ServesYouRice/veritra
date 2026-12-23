import 'block_actions.dart';
import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/app_state.dart';
import '../../ui/avatar.dart';
import '../../ui/format.dart';
import '../../ui/tokens.dart';
import '../../ui/widgets/constrained_body.dart';
import '../../ui/widgets/empty_state.dart';
import '../../ui/widgets/large_title_bar.dart';
import '../../ui/widgets/refresh_action.dart';
import '../../ui/widgets/section_header.dart';
import '../../ui/widgets/tile_group.dart';
import '../../l10n/l10n.dart';

/// Review and undo blocks. Blocking is enforced by the server for delivery;
/// it is not a claim about the other person's device, and the copy here says
/// so rather than implying messages are deleted for them.
class BlockedAccountsScreen extends StatefulWidget {
  const BlockedAccountsScreen({required this.state, super.key});

  final AppState state;

  @override
  State<BlockedAccountsScreen> createState() => _BlockedAccountsScreenState();
}

class _BlockedAccountsScreenState extends State<BlockedAccountsScreen> {
  @override
  void initState() {
    super.initState();
    // Deferred: refreshBlocks notifies listeners synchronously, which would
    // rebuild ancestors mid-build if started directly from initState.
    scheduleMicrotask(() {
      if (mounted) {
        widget.state.refreshBlocks();
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final state = widget.state;
    return AnimatedBuilder(
      animation: state,
      builder: (context, _) {
        final blocks = state.blockedAccounts;
        final error = state.errorFor(Ops.blocks);
        return Scaffold(
          appBar: LargeTitleBar(
            title: context.l10n.settingsBlockedAccounts,
            actions: <Widget>[RefreshAction(onRefresh: state.refreshBlocks)],
          ),
          body: RefreshIndicator(
            onRefresh: state.refreshBlocks,
            child: ConstrainedBody(
              maxWidth: BoneSpacing.maxSettingsWidth,
              child: blocks.isEmpty
                  ? ListView(
                      physics: const AlwaysScrollableScrollPhysics(),
                      children: <Widget>[
                        _InvitesFromStrangers(state: state),
                        const SizedBox(height: 120),
                        if (!state.blocksLoaded && state.isBusy(Ops.blocks))
                          const Center(child: CircularProgressIndicator())
                        else if (error != null)
                          _ErrorState(
                            message: error,
                            onRetry: state.refreshBlocks,
                          )
                        else
                          EmptyState(
                            icon: Icons.block_outlined,
                            title: context.l10n.blockedEmptyTitle,
                            message: context.l10n.blockedEmptyMessage,
                          ),
                      ],
                    )
                  // Dividers dropped for the same reason as the chat list:
                  // rows separate by spacing, not by a rule between them.
                  : ListView.builder(
                      physics: const AlwaysScrollableScrollPhysics(),
                      padding: const EdgeInsets.symmetric(
                        horizontal: BoneSpacing.sm,
                        vertical: BoneSpacing.sm,
                      ),
                      itemCount: blocks.length + 1,
                      itemBuilder: (context, index) {
                        if (index == 0)
                          return _InvitesFromStrangers(state: state);
                        final block = blocks[index - 1];
                        final label = accountLabel(
                          block.accountId,
                          block.username,
                        );
                        final colors =
                            avatarColorsFor(context, block.accountId);
                        return MergeSemantics(
                          child: ListTile(
                            leading: ExcludeSemantics(
                              child: Container(
                                width: 40,
                                height: 40,
                                alignment: Alignment.center,
                                decoration: BoxDecoration(
                                  color: colors.fill,
                                  shape: BoxShape.circle,
                                  border: Border.all(color: colors.ring),
                                ),
                                child: Icon(
                                  Icons.person_off_outlined,
                                  size: 18,
                                  color: colors.glyph,
                                ),
                              ),
                            ),
                            title: Text(label),
                            subtitle: Text(
                              block.createdAt == null
                                  ? context.l10n.blockedLabel
                                  : context.l10n.blockedOn(
                                      formatDate(context, block.createdAt!),
                                    ),
                            ),
                            trailing: TextButton(
                              onPressed: state.isBusy(Ops.blocks)
                                  ? null
                                  : () =>
                                      _unblock(context, block.accountId, label),
                              child: Text(context.l10n.blockedUnblock),
                            ),
                          ),
                        );
                      },
                    ),
            ),
          ),
        );
      },
    );
  }

  // U16: the snackbar offers Undo, which blocks them again.
  Future<void> _unblock(BuildContext context, String accountId, String label) =>
      toggleBlock(
        context,
        widget.state,
        accountId: accountId,
        label: label,
        blocked: true,
      );
}

class _ErrorState extends StatelessWidget {
  const _ErrorState({required this.message, required this.onRetry});

  final String message;
  final Future<void> Function() onRetry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.all(32),
      child: Column(
        children: <Widget>[
          Icon(
            Icons.cloud_off_outlined,
            size: 48,
            color: theme.colorScheme.onSurfaceVariant,
          ),
          const SizedBox(height: 16),
          Text(
            context.l10n.blockedLoadFailed,
            style: theme.textTheme.titleMedium,
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 8),
          Text(
            message,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 16),
          FilledButton.icon(
            onPressed: onRetry,
            icon: const Icon(Icons.refresh),
            label: Text(context.l10n.commonRetry),
          ),
        ],
      ),
    );
  }
}

/// Who may invite this account into a community (owner decision 2026-11-21):
/// off by default; on, an invitation from someone this account shares no
/// group or conversation with is refused. It sits with the blocks because
/// both decide who can reach this account, and the Settings tab has no room
/// for another row (U18).
class _InvitesFromStrangers extends StatelessWidget {
  const _InvitesFromStrangers({required this.state});

  final AppState state;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        SectionHeader(l10n.settingsInvitesSection),
        TileGroup(
          children: <Widget>[
            SwitchListTile(
              key: const ValueKey<String>('settings-invites-shared-only'),
              secondary: const Icon(Icons.group_add_outlined),
              title: Text(l10n.settingsInvitesSharedOnlyTitle),
              subtitle: Text(l10n.settingsInvitesSharedOnlyNote),
              value: state.communityInvitesSharedOnly,
              onChanged: state.setCommunityInvitesSharedOnly,
            ),
          ],
        ),
      ],
    );
  }
}
