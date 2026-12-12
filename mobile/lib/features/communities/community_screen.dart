import 'package:flutter/material.dart';

import '../../core/app_state.dart';
import '../../core/models.dart';
import '../../l10n/l10n.dart';
import '../../ui/avatar.dart';
import '../../ui/reauthenticate.dart';
import '../../ui/photo_avatar.dart';
import '../../ui/motion.dart';
import '../../ui/tokens.dart';
import '../../ui/validation.dart';
import '../../ui/widgets/refresh_action.dart';
import '../../ui/widgets/constrained_body.dart';
import '../../ui/widgets/empty_state.dart';
import '../../ui/widgets/large_title_bar.dart';
import '../../ui/widgets/section_header.dart';
import '../../ui/widgets/status_pill.dart';
import '../../ui/widgets/tile_group.dart';
import '../chat/chat_screen.dart';
import '../chat/roles_screen.dart';
import '../reports/owner_reports_screen.dart';
import 'membership_screens.dart';
import 'community_info_screen.dart';
import 'create_channel_screen.dart';
import 'edit_info_dialog.dart';

/// Shared community/channel name prompt dialog used by both compact
/// [CommunityScreen] and desktop `CommunityWorkspace`.
Future<String?> createCommunityDialog(
  BuildContext context, {
  String? title,
  String? label,
}) =>
    showDialog<String>(
      context: context,
      builder: (_) => _NamePrompt(
        title: title ?? context.l10n.communityNew,
        label: label ?? context.l10n.communityName,
      ),
    );

/// Communities: create a community, add channels, and open channel
/// conversations. Communities and channels are listed from the server
/// (`GET /communities`), plus every community_channel conversation the
/// account is a member of.
class CommunityScreen extends StatelessWidget {
  const CommunityScreen({required this.state, super.key});

  final AppState state;

  @override
  Widget build(BuildContext context) {
    // Listens itself: the app root no longer rebuilds every page on each
    // notification (T49C-1).
    return ListenableBuilder(
      listenable: state,
      builder: (context, _) => _build(context),
    );
  }

  Widget _build(BuildContext context) {
    final channelConversations =
        state.conversations.where((c) => c.isChannel).toList();
    final hasContent =
        state.communities.isNotEmpty || channelConversations.isNotEmpty;
    return Scaffold(
      // Join and New are words in the top bar, not an icon and a floating
      // button that covers the last card (UI audit U31).
      appBar: LargeTitleBar(
        title: context.l10n.navCommunities,
        actions: <Widget>[
          _BarAction(
            icon: Icons.link,
            label: context.l10n.communityJoinAction,
            tooltip: context.l10n.joinTitle,
            onPressed: () => _join(context),
          ),
          _BarAction(
            icon: Icons.group_add_outlined,
            label: context.l10n.communityNewAction,
            tooltip: context.l10n.communityNew,
            onPressed: state.busy ? null : () => _createCommunity(context),
          ),
          RefreshAction(onRefresh: state.refreshCommunities),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: state.refreshCommunities,
        child: !hasContent
            ? ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                children: <Widget>[
                  const SizedBox(height: 120),
                  // First-load vs. genuinely empty: a spinner until the initial
                  // fetch resolves, then the empty state.
                  if (!state.communitiesLoaded)
                    const Center(child: CircularProgressIndicator())
                  else
                    EmptyState(
                      icon: Icons.groups_outlined,
                      title: context.l10n.communityEmptyTitle,
                      message: context.l10n.communityEmptyMessage,
                      // Both ways in: make one, or join one with a link.
                      action: Wrap(
                        alignment: WrapAlignment.center,
                        spacing: BoneSpacing.md,
                        runSpacing: BoneSpacing.sm,
                        children: <Widget>[
                          FilledButton.icon(
                            onPressed: state.busy
                                ? null
                                : () => _createCommunity(context),
                            icon: const Icon(Icons.group_add_outlined),
                            label: Text(context.l10n.communityNew),
                          ),
                          OutlinedButton.icon(
                            onPressed: () => _join(context),
                            icon: const Icon(Icons.link),
                            label: Text(context.l10n.joinTitle),
                          ),
                        ],
                      ),
                    ),
                ],
              )
            : ConstrainedBody(
                child: ListView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 88),
                  children: <Widget>[
                    // Channels are navigable inside their community card, which
                    // is the only place they appear; the old duplicate
                    // "Channels you are in" section listed the same rows again
                    // with different behaviour.
                    for (final community in state.communities)
                      _CommunityCard(
                        state: state,
                        community: community,
                        onCreateChannel: () =>
                            _createChannel(context, community),
                        onOpenDetails: () => Navigator.of(context).push(
                          sharedAxisRoute<void>(
                            (_) => CommunityDetailsScreen(
                              state: state,
                              community: community,
                            ),
                          ),
                        ),
                        onOpenChannel: (conversationId, channelId) =>
                            _openChannel(context, conversationId,
                                channelId: channelId),
                      ),
                    if (_orphanChannels(state).isNotEmpty) ...<Widget>[
                      SectionHeader(context.l10n.communityOtherChannels),
                      TileGroup(
                        children: <Widget>[
                          for (final conversation in _orphanChannels(state))
                            ListTile(
                              leading: const Icon(Icons.tag),
                              title: Text(
                                conversation.title ??
                                    context.l10n.searchTypeChannel,
                              ),
                              subtitle:
                                  Text(context.l10n.communityChannelSubtitle),
                              onTap: () =>
                                  _openChannel(context, conversation.id),
                            ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
      ),
    );
  }

  void _join(BuildContext context) => Navigator.of(context).push(
        sharedAxisRoute<void>((_) => JoinByLinkScreen(state: state)),
      );

  /// [channelId] is set for a channel inside a community's shared group,
  /// which holds every open channel: the chat then shows and posts to that
  /// channel only.
  void _openChannel(BuildContext context, String conversationId,
      {String? channelId}) {
    state.selectChannel(conversationId, channelId);
    state.selectAndPrepare(conversationId);
    Navigator.of(context).push(
      sharedAxisRoute<void>(
        (_) => ChatScreen(
          state: state,
          conversationId: conversationId,
        ),
      ),
    );
  }

  /// Channel conversations whose community is not in the listed set — for
  /// example a channel in a community the account can no longer list. Without
  /// this fallback they would be unreachable.
  static List<Conversation> _orphanChannels(AppState state) =>
      orphanChannelConversations(state);

  Future<void> _createCommunity(BuildContext context) async {
    final name = await _promptForName(
      context,
      title: context.l10n.communityNew,
      label: context.l10n.communityName,
    );
    if (name == null || name.isEmpty) {
      return;
    }
    final community = await state.createCommunity(name);
    if (!context.mounted) {
      return;
    }
    if (community == null && state.error != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(state.error!)),
      );
    }
  }

  Future<void> _createChannel(
    BuildContext context,
    Community community,
  ) async {
    // Legacy communities put every member in each channel. Keep their
    // existing form; a selective member picker would promise false privacy.
    if (community.sharedConversationId == null) {
      final name = await _promptForName(context,
          title: context.l10n.communityNewChannelIn(
              state.communityDisplayName(community) ??
                  context.l10n.communityPlaceholderName),
          label: context.l10n.communityChannelName);
      if (name != null && name.isNotEmpty) {
        await state.createChannel(community.id, name);
        if (!context.mounted) return;
        final skipped = state.lastChannelSkippedMembers;
        if (state.error != null) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(state.error!)),
          );
        } else if (skipped > 0) {
          // D134: members in too many chats were left out, not refused.
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
                content: Text(context.l10n.channelMembersSkipped(skipped))),
          );
        }
      }
      return;
    }
    await CreateChannelScreen.open(context, state, community);
  }

  /// The trimmed name, or null when cancelled.
  Future<String?> _promptForName(
    BuildContext context, {
    required String title,
    required String label,
  }) =>
      showDialog<String>(
        context: context,
        builder: (_) => _NamePrompt(title: title, label: label),
      );
}

/// The name dialog owns its controller, so it is disposed only once the
/// dialog has left the tree: disposing it when the dialog's future completed
/// broke the exit animation, which still rebuilds the field.
class _NamePrompt extends StatefulWidget {
  const _NamePrompt({required this.title, required this.label});

  final String title;
  final String label;

  @override
  State<_NamePrompt> createState() => _NamePromptState();
}

class _NamePromptState extends State<_NamePrompt> {
  final _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      ValueListenableBuilder<TextEditingValue>(
        valueListenable: _controller,
        builder: (context, value, _) {
          // Checked here so the reason sits under the field; an empty name
          // used to close the dialog and do nothing.
          final error = infoNameError(value.text, l10n: context.l10n);
          // An untouched field reads as a prompt, not an error; Create
          // still stays disabled until the name is valid.
          final shown = value.text.isEmpty ? null : error;
          void submit() {
            if (error == null) Navigator.of(context).pop(value.text.trim());
          }

          return AlertDialog(
            title: Text(widget.title),
            content: TextField(
              controller: _controller,
              autofocus: true,
              textInputAction: TextInputAction.done,
              textCapitalization: TextCapitalization.words,
              onSubmitted: (_) => submit(),
              decoration: InputDecoration(
                labelText: widget.label,
                errorText: shown,
              ),
            ),
            actions: <Widget>[
              TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: Text(context.l10n.commonCancel),
              ),
              FilledButton(
                onPressed: error == null ? submit : null,
                child: Text(context.l10n.commonCreate),
              ),
            ],
          );
        },
      );
}

class _CommunityCard extends StatefulWidget {
  const _CommunityCard({
    required this.state,
    required this.community,
    required this.onCreateChannel,
    required this.onOpenDetails,
    required this.onOpenChannel,
  });

  final AppState state;
  final Community community;
  final VoidCallback onCreateChannel;
  final VoidCallback onOpenDetails;
  final void Function(String conversationId, String? channelId) onOpenChannel;

  @override
  State<_CommunityCard> createState() => _CommunityCardState();
}

class _CommunityCardState extends State<_CommunityCard> {
  final Set<String> _collapsed = <String>{};

  AppState get state => widget.state;
  Community get community => widget.community;

  @override
  Widget build(BuildContext context) {
    final channels =
        state.channelsByCommunity[community.id] ?? const <Channel>[];
    final colors = avatarColorsFor(context, community.id);
    final icon = state.communityIcon(community);
    // C3: channels grouped by their encrypted category; uncategorised first.
    final categories = state.communityCategories(community.id);
    final placed = <String?, List<Channel>>{};
    for (final channel in channels) {
      (placed[state.channelCategory(channel)] ??= <Channel>[]).add(channel);
    }
    final groups = <(String?, List<Channel>)>[
      if (placed[null] != null) (null, placed[null]!),
      for (final id in categories)
        if (placed[id] != null) (id, placed[id]!),
    ];
    return Padding(
      padding: const EdgeInsets.only(bottom: BoneSpacing.md),
      child: TileGroup(
        children: <Widget>[
          ListTile(
            // Decorative: the community name is already the tile title.
            leading: ExcludeSemantics(
              child: icon != null
                  ? PhotoAvatar(
                      png: icon.png,
                      radius: 20,
                      fallback: const Icon(Icons.groups_outlined, size: 18))
                  : Container(
                      width: 40,
                      height: 40,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: colors.fill,
                        shape: BoxShape.circle,
                        border: Border.all(color: colors.ring),
                      ),
                      child: Icon(
                        Icons.groups_outlined,
                        size: 18,
                        color: colors.glyph,
                      ),
                    ),
            ),
            title: Text(state.communityDisplayName(community) ??
                context.l10n.communityPlaceholderName),
            subtitle: Text(
              channels.isEmpty
                  ? context.l10n.communityNoChannels
                  : context.l10n.communityChannelCount(channels.length),
            ),
            onTap: widget.onOpenDetails,
            // The five actions sit behind one menu: five icon buttons left
            // the name 0 dp wide at 360 dp (UI audit U1).
            trailing: _actionsMenu(context, categories),
          ),
          if (channels.isEmpty)
            ListTile(
              dense: true,
              leading: const SizedBox(width: 40, child: Icon(Icons.tag)),
              title: Text(context.l10n.communityNoChannels),
              subtitle: Text(context.l10n.communityNoChannelsHint),
            ),
          for (final (category, members) in groups) ...<Widget>[
            if (category != null)
              ListTile(
                dense: true,
                leading: SizedBox(
                  width: 40,
                  child: Icon(
                    _collapsed.contains(category)
                        ? Icons.chevron_right
                        : Icons.expand_more,
                    size: 18,
                  ),
                ),
                title: Text(
                  state.categoryDisplayName(category) ??
                      context.l10n.communityCategoryPlaceholder,
                  style: Theme.of(context).textTheme.labelSmall,
                ),
                onTap: () => setState(() {
                  if (!_collapsed.add(category)) {
                    _collapsed.remove(category);
                  }
                }),
              ),
            if (category == null || !_collapsed.contains(category))
              for (final channel in members)
                _ChannelTile(
                  channel: channel,
                  title: state.channelDisplayName(channel) ??
                      (channel.kind == 'private'
                          ? context.l10n.channelPrivatePlaceholderName
                          : context.l10n.channelPlaceholderName),
                  topic: state.channelTopic(channel),
                  conversationId: _conversationIdFor(channel),
                  unreadCount: _unreadFor(channel),
                  onOpen: widget.onOpenChannel,
                  // C3: editing shows only where every other device will accept
                  // the edit (the verified role state, D80). Accessed on long
                  // press so every channel row stays uncluttered.
                  onEdit: channel.isRouted &&
                          _conversationIdFor(channel) != null &&
                          state.mayEditCommunityInfo(community.id, 'channel')
                      ? () => _editInfo(context, channel: channel)
                      : null,
                ),
          ],
        ],
      ),
    );
  }

  /// One labelled menu for everything the account may do to this community:
  /// edit, categories and icon, roles, reports and a new channel. Null when
  /// none applies, so a plain member sees no menu.
  Widget? _actionsMenu(BuildContext context, List<String> categories) {
    final l10n = context.l10n;
    final canEdit = state.mayEditCommunityInfo(community.id, 'community');
    final shared = community.sharedConversationId;
    final actions = <({String key, Key? itemKey, IconData icon, String label})>[
      if (canEdit)
        (
          key: 'edit',
          itemKey: null,
          icon: Icons.edit_outlined,
          label: l10n.communityEditInfo,
        ),
      if (shared != null && (canEdit || categories.isNotEmpty))
        (
          key: 'info',
          itemKey: Key('community-info-${community.id}'),
          icon: Icons.folder_outlined,
          label: l10n.communityInfoOpen,
        ),
      // C4: the shared group's verified roles.
      if (shared != null)
        (
          key: 'roles',
          itemKey: Key('community-roles-${community.id}'),
          icon: Icons.admin_panel_settings_outlined,
          label: l10n.rolesTitle,
        ),
      // C6: this moderator's report inbox in the community.
      if (state.moderatesCommunity(community.id))
        (
          key: 'reports',
          itemKey: Key('community-reports-${community.id}'),
          icon: Icons.flag_outlined,
          label: l10n.c6ReportsTitle,
        ),
      if (state.canCreateChannel(community.id))
        (
          key: 'channel',
          itemKey: null,
          icon: Icons.add,
          label: l10n.communityNewChannel,
        ),
    ];
    if (actions.isEmpty) return null;
    return PopupMenuButton<String>(
      tooltip: l10n.communityActionsTooltip(
          state.communityDisplayName(community) ??
              l10n.communityPlaceholderName),
      onSelected: (action) {
        switch (action) {
          case 'edit':
            _editInfo(context);
          case 'info':
            Navigator.of(context).push(
              sharedAxisRoute<void>(
                (_) => CommunityInfoScreen(state: state, community: community),
              ),
            );
          case 'roles':
            Navigator.of(context).push(
              sharedAxisRoute<void>(
                (_) => RolesScreen(
                    state: state,
                    conversationId: community.sharedConversationId!),
              ),
            );
          case 'reports':
            Navigator.of(context).push(
              sharedAxisRoute<void>(
                (_) => OwnerReportsScreen(
                  state: state,
                  communityId: community.id,
                  reauthenticate: (context) =>
                      promptReauthenticate(context, state),
                ),
              ),
            );
          case 'channel':
            widget.onCreateChannel();
        }
      },
      itemBuilder: (_) => <PopupMenuEntry<String>>[
        for (final action in actions)
          PopupMenuItem<String>(
            key: action.itemKey,
            value: action.key,
            // Editing and creating wait for the busy operation to finish.
            enabled: !state.busy ||
                (action.key != 'edit' && action.key != 'channel'),
            child: Row(
              children: <Widget>[
                Icon(action.icon, size: 20),
                const SizedBox(width: BoneSpacing.md),
                Flexible(child: Text(action.label)),
              ],
            ),
          ),
      ],
    );
  }

  /// Keep drafts open until the encrypted write completes successfully.
  Future<void> _editInfo(BuildContext context, {Channel? channel}) =>
      showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (_) => EditInfoDialog(
          state: state,
          community: community,
          channel: channel,
        ),
      );

  /// The conversation backing a channel, if this account is a member of it.
  /// A routed channel names its group; a legacy channel has a conversation
  /// of its own that names the channel.
  String? _conversationIdFor(Channel channel) => state.conversations
      .where((conversation) => channel.isRouted
          ? conversation.id == channel.conversationId
          : conversation.channelId == channel.id)
      .firstOrNull
      ?.id;

  int _unreadFor(Channel channel) =>
      state.conversations
          .where((conversation) => channel.isRouted
              ? conversation.id == channel.conversationId
              : conversation.channelId == channel.id)
          .firstOrNull
          ?.unreadCount ??
      0;
}

/// A channel row inside its community card. Rows without a backing
/// conversation say why they cannot be opened instead of silently ignoring
/// the tap.
class _ChannelTile extends StatelessWidget {
  const _ChannelTile({
    required this.channel,
    required this.title,
    required this.topic,
    required this.onEdit,
    required this.conversationId,
    required this.unreadCount,
    required this.onOpen,
  });

  final Channel channel;
  final String title;
  final String? topic;
  final VoidCallback? onEdit;
  final String? conversationId;
  final int unreadCount;
  final void Function(String conversationId, String? channelId) onOpen;

  @override
  Widget build(BuildContext context) {
    final id = conversationId;
    final hasUnread = unreadCount > 0;
    return ListTile(
      dense: true,
      enabled: id != null,
      // A padlock marks a private channel of a shared-layout community; a
      // legacy community's channels hold every member, so none shows one.
      leading: SizedBox(
        width: 40,
        child: channel.isRouted && channel.kind == 'private'
            ? Icon(Icons.lock_outline,
                semanticLabel: context.l10n.channelPrivate)
            : const Icon(Icons.tag),
      ),
      title: Text(
        title,
        style: hasUnread ? const TextStyle(fontWeight: FontWeight.w700) : null,
      ),
      subtitle: id == null
          ? Text(context.l10n.communityNotMember)
          : topic == null
              ? null
              : Text(topic!, maxLines: 1, overflow: TextOverflow.ellipsis),
      // The edit button stays visible: a long-press alone is invisible to
      // most people, to a mouse and to screen readers.
      trailing: !hasUnread && onEdit == null
          ? null
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                if (hasUnread)
                  StatusDot(
                    semanticsLabel:
                        context.l10n.chatListUnreadSpoken(unreadCount),
                  ),
                if (onEdit != null)
                  IconButton(
                    tooltip: context.l10n.channelEditInfo,
                    onPressed: onEdit,
                    icon: const Icon(Icons.edit_outlined),
                  ),
              ],
            ),
      onLongPress: onEdit,
      onTap: id == null
          ? null
          : () => onOpen(
                id,
                // Open and announcement channels share one group; a private
                // channel is a group of its own.
                channel.isRouted && channel.kind != 'private'
                    ? channel.id
                    : null,
              ),
    );
  }
}

/// A top-bar action with a short visible label. [tooltip] is its full name
/// for long-press and screen readers. At large text sizes the words no longer
/// fit beside the title, so it falls back to its icon (still named).
class _BarAction extends StatelessWidget {
  const _BarAction({
    required this.icon,
    required this.label,
    required this.tooltip,
    required this.onPressed,
  });

  final IconData icon;
  final String label;
  final String tooltip;
  final VoidCallback? onPressed;

  /// Words stay up to this text scale.
  static const double _wordsUntilScale = 1.3;

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.textScalerOf(context).scale(14) / 14 > _wordsUntilScale) {
      return IconButton(
        tooltip: tooltip,
        onPressed: onPressed,
        icon: Icon(icon),
      );
    }
    return Tooltip(
      message: tooltip,
      excludeFromSemantics: true,
      child: Semantics(
        button: true,
        enabled: onPressed != null,
        label: tooltip,
        excludeSemantics: true,
        onTap: onPressed,
        child: TextButton(
          onPressed: onPressed,
          style: TextButton.styleFrom(
            // Tight, so the title keeps its width at 320 dp.
            padding: const EdgeInsets.symmetric(horizontal: 6),
            minimumSize: const Size(48, 48),
          ),
          child: Text(label),
        ),
      ),
    );
  }
}

/// Channel conversations whose community or channel is missing from the
/// listed metadata. Both community views list them, so they stay reachable.
List<Conversation> orphanChannelConversations(AppState state) {
  final known = <String>{
    for (final channels in state.channelsByCommunity.values)
      for (final channel in channels) channel.id,
  };
  return state.conversations
      .where((conversation) =>
          conversation.isChannel &&
          !conversation.isCommunityShared &&
          (conversation.channelId == null ||
              !known.contains(conversation.channelId)))
      .toList(growable: false);
}
