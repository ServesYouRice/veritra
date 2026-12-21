import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/app_state.dart';
import '../../core/community_name_search.dart';
import '../../core/models.dart';
import '../../storage/message_search.dart';
import '../../ui/avatar.dart';
import '../../ui/format.dart';
import '../../ui/motion.dart';
import '../../ui/tokens.dart';
import '../../ui/widgets/constrained_body.dart';
import '../../ui/widgets/empty_state.dart';
import '../../ui/widgets/section_header.dart';
import '../chat/chat_list_screen.dart'
    show conversationAvatar, conversationTitle;
import '../chat/chat_screen.dart';
import '../../l10n/l10n.dart';

/// Two searches, kept apart so a message search can never reach the server.
///
/// Messages (the default) searches the text this device holds, in the
/// encrypted local database (W10): the query is never sent anywhere.
///
/// People and communities finds communities and channels by name on this
/// device, in the encrypted records it decrypted (C3: the server keeps no
/// names since migration 0082), and accounts through the server, by exact
/// username or account ID only so the user directory cannot be enumerated.
/// Only this mode sends the query, only when the user submits it (Enter or
/// the search button, never while typing, so prefixes of what is typed never
/// reach the server), and only when it clearly names a person: `@` and a
/// username, or an account ID ([accountLookupQuery]). A bare word may be a
/// community's name, so it stays on the device. Local community and channel
/// hits update as the user types.
/// Message contents are ciphertext on the server and cannot be searched
/// there by design.
class SearchScreen extends StatefulWidget {
  const SearchScreen({
    required this.state,
    this.conversationId,
    super.key,
  });

  final AppState state;

  /// When opened from inside a chat (Ctrl+F or Conversation Details), scopes
  /// message search to this conversation by default with a 1-tap toggle to
  /// search all local chats.
  final String? conversationId;

  @override
  State<SearchScreen> createState() => _SearchScreenState();
}

enum _SearchMode { messages, people }

class _SearchScreenState extends State<SearchScreen> {
  /// The account whose conversation is being started, if any.
  String? _startingAccountId;

  final query = TextEditingController();
  Timer? _debounce;
  _SearchMode mode = _SearchMode.messages;
  late bool _scopeToConversation = widget.conversationId != null;
  List<MessageSearchHit> messageHits = <MessageSearchHit>[];
  List<MetadataSearchResult> results = <MetadataSearchResult>[];
  bool searching = false;
  bool searched = false;
  int _generation = 0;

  // Results show message text, so Search holds the screen guard itself,
  // whatever is open behind it.
  @override
  void initState() {
    super.initState();
    widget.state.enterChatView();
    widget.state.addListener(_historyMayHaveChanged);
  }

  @override
  void didUpdateWidget(SearchScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.state, widget.state)) {
      oldWidget.state.leaveChatView();
      oldWidget.state.removeListener(_historyMayHaveChanged);
      widget.state.enterChatView();
      widget.state.addListener(_historyMayHaveChanged);
    }
  }

  @override
  void dispose() {
    widget.state.leaveChatView();
    widget.state.removeListener(_historyMayHaveChanged);
    _debounce?.cancel();
    _expiry?.cancel();
    query.dispose();
    super.dispose();
  }

  /// The account the shown message hits belong to.
  String? _hitsAccount;

  /// Fires when the next shown hit expires.
  Timer? _expiry;

  /// A delete, edit, hide, expiry or account change may have changed what
  /// the shown hits may say, so they are asked for again; also while Search
  /// is behind an open chat. Hits from another account go at once.
  void _historyMayHaveChanged() {
    // The session ended (sign-out, or the server's 401): nothing of it stays
    // on screen, nothing is searched again, and Search closes.
    if (widget.state.session == null) {
      _generation++;
      _debounce?.cancel();
      _expiry?.cancel();
      if (messageHits.isNotEmpty || results.isNotEmpty || searched) {
        setState(() {
          messageHits = <MessageSearchHit>[];
          results = <MetadataSearchResult>[];
          searched = false;
        });
      }
      final route = ModalRoute.of(context);
      if (route != null && route.isActive && !route.isFirst) {
        Navigator.of(context).removeRoute(route);
      }
      return;
    }
    if (mode != _SearchMode.messages || !searched) return;
    if (widget.state.session?.accountId != _hitsAccount) {
      _generation++;
      setState(() => messageHits = <MessageSearchHit>[]);
    }
    if (_refreshQueued) return;
    _refreshQueued = true;
    scheduleMicrotask(() {
      _refreshQueued = false;
      if (mounted && mode == _SearchMode.messages && searched) {
        unawaited(_search(query.text));
      }
    });
  }

  bool _refreshQueued = false;

  /// [hits] without those past their expiry, and a timer for the next one.
  List<MessageSearchHit> _unexpired(List<MessageSearchHit> hits) {
    _expiry?.cancel();
    final now = DateTime.now().millisecondsSinceEpoch;
    final live = hits
        .where((hit) => hit.expiresAt == null || hit.expiresAt! > now)
        .toList(growable: false);
    final next = live
        .map((hit) => hit.expiresAt)
        .whereType<int>()
        .fold<int?>(null, (a, b) => a == null || b < a ? b : a);
    if (next != null) {
      _expiry = Timer(Duration(milliseconds: next - now), () {
        if (mounted) setState(() => messageHits = _unexpired(messageHits));
      });
    }
    return live;
  }

  void _onChanged(String value) {
    _debounce?.cancel();
    if (mode == _SearchMode.messages) {
      _debounce = Timer(
        const Duration(milliseconds: 150),
        () => _search(value),
      );
      return;
    }
    // People and communities: only this device's names follow the typing.
    // The account lookup waits for a submit, and an answer for older text
    // is dropped.
    _searchLocally(value);
  }

  void _onSubmitted(String value) {
    _debounce?.cancel();
    if (mode == _SearchMode.messages) {
      _search(value);
      return;
    }
    _lookUp(value);
  }

  void _setMode(_SearchMode next) {
    if (next == mode) return;
    _generation++;
    _debounce?.cancel();
    setState(() {
      mode = next;
      searching = false;
      searched = false;
      results = <MetadataSearchResult>[];
      messageHits = <MessageSearchHit>[];
    });
    // What was typed for one search is never carried into the other: words
    // typed to find a message must not be sent as a server query. Leaving
    // Messages for People clears the field; the user types a new query.
    query.clear();
  }

  void _clear() {
    _generation++;
    _debounce?.cancel();
    query.clear();
    setState(() {
      results = <MetadataSearchResult>[];
      messageHits = <MessageSearchHit>[];
      searching = false;
      searched = false;
    });
  }

  void _setScope(bool thisChat) {
    if (_scopeToConversation == thisChat) return;
    setState(() => _scopeToConversation = thisChat);
    unawaited(_search(query.text));
  }

  Future<void> _search(String value) async {
    final generation = ++_generation;
    final trimmed = value.trim();
    if (trimmed.isEmpty) {
      setState(() {
        results = <MetadataSearchResult>[];
        messageHits = <MessageSearchHit>[];
        searched = false;
      });
      return;
    }
    if (mode == _SearchMode.messages) {
      // No session, no search of its database.
      if (widget.state.session == null) return;
      try {
        // "This chat" is asked of the store, before its result limit.
        final hits = await widget.state.searchMessages(
          trimmed,
          conversationId: _scopeToConversation ? widget.conversationId : null,
        );
        if (!mounted || generation != _generation) return;
        setState(() {
          messageHits = _unexpired(hits);
          _hitsAccount = widget.state.session?.accountId;
          searched = true;
        });
      } catch (_) {
        if (!mounted || generation != _generation) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(context.l10n.searchMessagesFailed)),
        );
      }
      return;
    }
  }

  /// Communities and channels: this device's decrypted names, shown at once.
  /// Nothing is sent. Returns the hits, or null for an empty query.
  List<MetadataSearchResult>? _searchLocally(String value) {
    _generation++;
    final trimmed = value.trim();
    if (trimmed.isEmpty) {
      setState(() {
        results = <MetadataSearchResult>[];
        searched = false;
        searching = false;
      });
      return null;
    }
    final local = widget.state.searchCommunityNamesLocally(trimmed);
    setState(() {
      results = local;
      searched = true;
      // A lookup for older text may still be running; its answer is dropped.
      searching = false;
    });
    return local;
  }

  /// A submitted query: the local hits, then accounts from the server, only
  /// for a query that clearly names a person ([accountLookupQuery]); any
  /// other query, a one-word community name included, is never sent.
  Future<void> _lookUp(String value) async {
    final local = _searchLocally(value);
    if (local == null) return;
    final generation = _generation;
    final account = accountLookupQuery(value);
    if (account == null) return;
    setState(() => searching = true);
    try {
      final found = await widget.state.searchMetadata(account);
      if (!mounted || generation != _generation) {
        return;
      }
      setState(() {
        // The server finds accounts only (C3); anything else it answered is
        // not trusted over the device's own records.
        results = <MetadataSearchResult>[
          ...found.where((result) => result.type == 'account'),
          ...local,
        ];
      });
    } catch (err) {
      if (!mounted || generation != _generation) {
        return;
      }
      // The local hits stay; only the account lookup failed.
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(err.toString())));
    } finally {
      if (mounted && generation == _generation) {
        setState(() => searching = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    // A pushed route: the results' actions and block state follow the app
    // state, which the root no longer rebuilds routes for (T49C-1).
    return ListenableBuilder(
      listenable: widget.state,
      builder: (context, _) => _build(context),
    );
  }

  Widget _build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Scaffold(
      appBar: AppBar(
        toolbarHeight: 64,
        titleSpacing: BoneSpacing.sm,
        // The field sits in the same pill the composer uses, so the two
        // typing surfaces in the app are the same object.
        title: ListenableBuilder(
          listenable: query,
          builder: (context, _) => Container(
            padding: const EdgeInsets.symmetric(horizontal: BoneSpacing.md),
            decoration: BoxDecoration(
              color: scheme.surfaceContainer,
              borderRadius: BorderRadius.circular(BoneRadii.pill),
              border: Border.all(color: scheme.outlineVariant),
            ),
            child: TextField(
              controller: query,
              autofocus: true,
              onChanged: _onChanged,
              textInputAction: TextInputAction.search,
              onSubmitted: _onSubmitted,
              style: theme.textTheme.bodyMedium,
              decoration: InputDecoration(
                // Messages, communities and channels are searched on this
                // device; only an account lookup goes to the server. Each
                // hint says what its mode finds.
                hintText: mode == _SearchMode.messages
                    ? context.l10n.searchMessagesHint
                    : context.l10n.searchHint,
                border: InputBorder.none,
                enabledBorder: InputBorder.none,
                focusedBorder: InputBorder.none,
                filled: false,
                isDense: true,
                contentPadding: const EdgeInsets.symmetric(vertical: 12),
                // In People mode the icon is the search button: the only
                // way, besides Enter, to send an account lookup.
                prefixIcon: mode == _SearchMode.people
                    ? IconButton(
                        key: const Key('search-submit'),
                        tooltip: context.l10n.searchLookUpAccount,
                        icon: const Icon(Icons.search, size: 20),
                        onPressed: () => _onSubmitted(query.text),
                      )
                    : const Icon(Icons.search, size: 20),
                prefixIconConstraints: const BoxConstraints(
                  minWidth: 32,
                  minHeight: 32,
                ),
                suffixIcon: query.text.isEmpty
                    ? null
                    : IconButton(
                        tooltip: context.l10n.searchClear,
                        icon: const Icon(Icons.close),
                        onPressed: _clear,
                      ),
              ),
            ),
          ),
        ),
        bottom: searching
            ? const PreferredSize(
                preferredSize: Size.fromHeight(2),
                child: LinearProgressIndicator(minHeight: 2),
              )
            : null,
      ),
      body: Column(
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.fromLTRB(
              BoneSpacing.gutter,
              BoneSpacing.sm,
              BoneSpacing.gutter,
              BoneSpacing.xs,
            ),
            child: SegmentedButton<_SearchMode>(
              showSelectedIcon: false,
              segments: <ButtonSegment<_SearchMode>>[
                ButtonSegment<_SearchMode>(
                  value: _SearchMode.messages,
                  label: Text(context.l10n.searchModeMessages),
                  icon: const Icon(Icons.chat_bubble_outline),
                ),
                ButtonSegment<_SearchMode>(
                  value: _SearchMode.people,
                  label: Text(context.l10n.searchModePeople),
                  icon: const Icon(Icons.groups_outlined),
                ),
              ],
              selected: <_SearchMode>{mode},
              onSelectionChanged: (selection) => _setMode(selection.single),
            ),
          ),
          if (mode == _SearchMode.messages && widget.conversationId != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(
                BoneSpacing.gutter,
                BoneSpacing.xs,
                BoneSpacing.gutter,
                BoneSpacing.xs,
              ),
              child: Wrap(
                spacing: BoneSpacing.sm,
                children: <Widget>[
                  ChoiceChip(
                    key: const Key('search-scope-this-chat'),
                    label: Text(context.l10n.chatSearchThisChat),
                    selected: _scopeToConversation,
                    onSelected: (_) => _setScope(true),
                  ),
                  ChoiceChip(
                    key: const Key('search-scope-all-chats'),
                    label: Text(context.l10n.chatSearchAllChats),
                    selected: !_scopeToConversation,
                    onSelected: (_) => _setScope(false),
                  ),
                ],
              ),
            ),
          Expanded(
            child: ConstrainedBody(
              child: mode == _SearchMode.messages
                  ? _messageResults(context)
                  : _peopleResults(context),
            ),
          ),
        ],
      ),
    );
  }

  Widget _messageResults(BuildContext context) {
    final theme = Theme.of(context);
    if (!searched) {
      return EmptyState(
        icon: Icons.search,
        title: context.l10n.searchMessagesIntroTitle,
        message: context.l10n.searchMessagesIntroMessage,
      );
    }
    final visibleHits = messageHits;
    if (visibleHits.isEmpty) {
      return EmptyState(
        icon: Icons.search_off,
        title: context.l10n.searchMessagesNoResultsTitle,
        message: context.l10n.searchMessagesNoResultsMessage,
      );
    }
    return ListView.builder(
      padding: const EdgeInsets.symmetric(
        horizontal: BoneSpacing.sm,
        vertical: BoneSpacing.sm,
      ),
      itemCount: visibleHits.length,
      itemBuilder: (context, index) {
        final hit = visibleHits[index];
        final conversation = widget.state.conversations
            .where((item) => item.id == hit.conversationId)
            .firstOrNull;
        final title = conversation == null
            ? context.l10n.searchTypeConversation
            : conversationTitle(
                context.l10n,
                conversation,
                profiles: widget.state.profiles,
              );
        return MergeSemantics(
          child: ListTile(
            leading: conversation == null
                ? const Icon(Icons.chat_bubble_outline)
                : conversationAvatar(
                    context,
                    conversation,
                    radius: 20,
                    profiles: widget.state.profiles,
                  ),
            // The date sits on the name line, so the snippet gets the full
            // width of the row below it.
            title: Row(
              children: <Widget>[
                Expanded(
                  child: Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const SizedBox(width: BoneSpacing.sm),
                Text(
                  formatDateTime(
                    context,
                    DateTime.fromMillisecondsSinceEpoch(
                      hit.createdAt,
                      isUtc: true,
                    ).toLocal(),
                  ),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
            subtitle: Text.rich(
              _snippetSpan(hit.snippet, theme.textTheme.bodyMedium),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            onTap: () => _openMessage(hit),
          ),
        );
      },
    );
  }

  /// The snippet with each match in bold.
  static TextSpan _snippetSpan(String snippet, TextStyle? style) {
    final spans = <InlineSpan>[];
    var marked = false;
    final buffer = StringBuffer();
    void flush() {
      if (buffer.isEmpty) return;
      spans.add(
        TextSpan(
          text: buffer.toString(),
          style: marked ? const TextStyle(fontWeight: FontWeight.w700) : null,
        ),
      );
      buffer.clear();
    }

    for (final unit in snippet.runes) {
      final char = String.fromCharCode(unit);
      if (char == snippetMatchStart || char == snippetMatchEnd) {
        flush();
        marked = char == snippetMatchStart;
      } else {
        buffer.write(char);
      }
    }
    flush();
    return TextSpan(style: style, children: spans);
  }

  /// Set while a result is being opened, so a double tap opens one chat.
  bool _opening = false;

  Future<void> _openMessage(MessageSearchHit hit) async {
    if (_opening) return;
    _opening = true;
    try {
      await _openMessageOnce(hit);
    } finally {
      _opening = false;
    }
  }

  Future<void> _openMessageOnce(MessageSearchHit hit) async {
    // The message may have gone since the list was drawn.
    final row = await widget.state.localStore.loadMessage(hit.key);
    if (!mounted) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    if (row == null ||
        row.deletedAt != null ||
        row.hiddenAt != null ||
        (row.expiresAt != null && row.expiresAt! <= now)) {
      unawaited(_search(query.text));
      return;
    }
    // A shared group shows one channel: the one the message was posted in,
    // while it is still an open or announcement channel of that group.
    final conversation = widget.state.conversations
        .where((item) => item.id == hit.conversationId)
        .firstOrNull;
    final channel = conversation?.communityId == null
        ? null
        : widget.state.channelsByCommunity[conversation!.communityId]
            ?.where(
              (item) =>
                  item.id == hit.channelId &&
                  item.conversationId == hit.conversationId &&
                  item.isRouted &&
                  item.kind != 'private',
            )
            .firstOrNull;
    // The channel shown before is shown again when that chat closes, so a
    // chat open underneath goes back to its own channel, files and draft.
    final previous = widget.state.selectedChannelFor(hit.conversationId);
    final selected = conversation != null &&
            conversation.isCommunityShared &&
            channel != null
        ? channel.id
        : null;
    if (selected != null) {
      widget.state.selectChannel(hit.conversationId, selected);
    }
    widget.state.selectAndPrepare(hit.conversationId);
    final closed = Navigator.of(context).push(
      sharedAxisRoute<void>(
        (_) => ChatScreen(
          state: widget.state,
          conversationId: hit.conversationId,
          initialMessageKey: hit.key,
        ),
      ),
    );
    // Waiting here also keeps a second tap from opening another chat.
    await closed;
    final state = widget.state;
    if (selected != null &&
        previous != selected &&
        state.session != null &&
        state.selectedChannelFor(hit.conversationId) == selected) {
      state.selectChannel(hit.conversationId, previous);
    }
  }

  Widget _peopleResults(BuildContext context) {
    return !searched
        ? EmptyState(
            icon: Icons.search,
            title: context.l10n.searchIntroTitle,
            message: context.l10n.searchIntroMessage,
          )
        : results.isEmpty
            ? EmptyState(
                icon: Icons.search_off,
                title: context.l10n.searchNoResultsTitle,
                message: context.l10n.searchNoResultsMessage,
              )
            : ListView(
                padding: const EdgeInsets.symmetric(
                  horizontal: BoneSpacing.sm,
                  vertical: BoneSpacing.sm,
                ),
                children: <Widget>[
                  // A heading per kind replaces the badge each row used to
                  // carry.
                  for (final type in _resultOrder)
                    if (results
                        .any((result) => result.type == type)) ...<Widget>[
                      SectionHeader(
                        _headingForType(type),
                        key: Key('search-heading-$type'),
                      ),
                      for (final result in results.where(
                        (result) => result.type == type,
                      ))
                        _resultRow(context, result),
                    ],
                ],
              );
  }

  /// The order of the headings in the People list.
  static const List<String> _resultOrder = <String>[
    'account',
    'community',
    'channel',
    'conversation',
  ];

  Widget _resultRow(BuildContext context, MetadataSearchResult result) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final action = _actionFor(result);
    // While a conversation is being started, account rows wait.
    final startingThis = _startingAccountId != null && result.type == 'account';
    final reason = _inertReason(result);
    final colors = avatarColorsFor(context, result.id);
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
              _iconForType(result.type),
              size: 18,
              color: colors.glyph,
            ),
          ),
        ),
        title: Text(result.label, maxLines: 1, overflow: TextOverflow.ellipsis),
        // Explains inert rows instead of leaving a dead tap target
        // unexplained; silent when the row works.
        subtitle: (reason ?? result.detail) == null
            ? null
            : Text(
                (reason ?? result.detail)!,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
        // A person row opens the person (their chat, where Block lives in
        // the details); there is no inline Block.
        enabled: action != null && !startingThis,
        onTap: startingThis ? null : action,
      ),
    );
  }

  VoidCallback? _actionFor(MetadataSearchResult result) {
    if (result.type == 'account') {
      return () async {
        // One start at a time: two taps would run two startConversation
        // calls that can both miss the existing DM, and each would open a
        // chat of its own.
        if (_startingAccountId != null) return;
        setState(() => _startingAccountId = result.id);
        try {
          // startConversation reuses the existing DM with this account rather
          // than creating a second, indistinguishable thread.
          final conversation = await widget.state.startConversation(
            kind: 'dm',
            memberAccountIds: <String>[result.id],
            memberNames: <String, String>{result.id: result.label},
          );
          if (!mounted) return;
          if (conversation == null) {
            final error = widget.state.error;
            if (error != null) {
              ScaffoldMessenger.of(
                context,
              ).showSnackBar(SnackBar(content: Text(error)));
            }
            return;
          }
          _open(conversation.id);
        } finally {
          if (mounted) setState(() => _startingAccountId = null);
        }
      };
    }
    if (result.type == 'channel') {
      final channel = widget.state.channelsByCommunity.values
          .expand((channels) => channels)
          .where((channel) => channel.id == result.id)
          .firstOrNull;
      return channel == null ? null : _openChannelAction(channel);
    }
    if (result.type == 'community') {
      final channels =
          widget.state.channelsByCommunity[result.id] ?? const <Channel>[];
      // A community is not a conversation. Navigate to a channel of it when
      // one is open to this account; otherwise the row stays explicitly
      // inert instead of looking tappable and doing nothing.
      for (final channel in channels) {
        final action = _openChannelAction(channel);
        if (action != null) return action;
      }
      return null;
    }
    if (result.type == 'conversation') {
      final matches = widget.state.conversations.where(
        (conversation) => conversation.id == result.id,
      );
      if (matches.isEmpty) return null;
      return () => _open(matches.first.id);
    }
    return null;
  }

  /// Opens [channel] as the community screen does, or null when this
  /// account is in no conversation for it. Open and announcement channels
  /// share the community's group, so the chat is told which one to show; a
  /// private channel is a group of its own.
  VoidCallback? _openChannelAction(Channel channel) {
    final conversationId = channelConversationId(
      channel,
      widget.state.conversations,
    );
    if (conversationId == null) return null;
    return () {
      widget.state.selectChannel(
        conversationId,
        channel.isRouted && channel.kind != 'private' ? channel.id : null,
      );
      _open(conversationId);
    };
  }

  void _open(String conversationId) {
    widget.state.selectAndPrepare(conversationId);
    Navigator.of(context).push(
      sharedAxisRoute<void>(
        (_) => ChatScreen(state: widget.state, conversationId: conversationId),
      ),
    );
  }

  /// Why a row cannot be opened, or null when it can.
  ///
  /// The result's kind used to be the first clause of this string; it is a
  /// pill on the title row now, which leaves this saying only the thing the
  /// user could not otherwise work out.
  String? _inertReason(MetadataSearchResult result) {
    if (_actionFor(result) != null) {
      return null;
    }
    switch (result.type) {
      case 'community':
        return context.l10n.searchNoOpenChannel;
      case 'channel':
        return context.l10n.communityNotMember;
      default:
        return null;
    }
  }

  IconData _iconForType(String type) {
    switch (type) {
      case 'conversation':
        return Icons.chat_bubble_outline;
      case 'community':
        return Icons.groups_outlined;
      case 'channel':
        return Icons.tag;
      case 'account':
        return Icons.person_outline;
      default:
        return Icons.search;
    }
  }

  String _headingForType(String type) {
    switch (type) {
      case 'conversation':
        return context.l10n.searchHeadingConversations;
      case 'community':
        return context.l10n.searchHeadingCommunities;
      case 'channel':
        return context.l10n.searchHeadingChannels;
      case 'account':
        return context.l10n.searchModePeople;
      default:
        return type;
    }
  }
}
