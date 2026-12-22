part of 'app_state.dart';

// Who a direct chat is with (owner 2026-12-22; docs/designs/
// L1-approved-devices.md, "Who a direct chat is with"). The server's list
// names the other person of a DM; this device checks that name against what
// it can tell itself ([DirectChatCryptoService]) before it shows, opens or
// uses one. A service without that part leaves the list as it is.

extension AppStateDirectChats on AppState {
  DirectChatCryptoService? get _directChats => switch (cryptoService) {
        final DirectChatCryptoService service => service,
        _ => null,
      };

  /// Works out who the direct chats of [list] are with, before it is shown.
  Future<void> _learnDirectChats(List<Conversation> list) async {
    try {
      await _directChats?.learnDirectChats(<ListedChat>[
        for (final item in list)
          (id: item.id, direct: item.isDm, person: item.peerAccountId),
      ]);
    } on Object catch (err) {
      // Asked again with the next list. Until then a chat not known yet has
      // the server's name and nothing can be sent in it.
      developer.log(
        'direct_chats_not_read ${err.runtimeType}',
        name: 'veritra.l1',
      );
    }
  }

  /// [list] with every direct chat shown as with the person it is with, and
  /// no group shown as one.
  List<Conversation> _withDirectPeople(
    List<Conversation> list,
    List<Conversation> before,
  ) {
    final service = _directChats;
    if (service == null) return list;
    var changed = false;
    Conversation checked(Conversation item) {
      final direct = service.knownDirect(item.id);
      if (direct == null || (!direct && !item.isDm)) return item;
      final earlier = before.where((c) => c.id == item.id).firstOrNull;
      if (!direct) {
        // As it was shown before the server called it a direct chat.
        changed = true;
        return earlier == null || earlier.isDm ? item.asGroup() : earlier;
      }
      final person = service.directPerson(item.id);
      if (item.isDirectWith(person)) return item;
      changed = true;
      // The name the server gave for them, now or earlier.
      return item.asDirectWith(
        person,
        username: item.peerAccountId == person
            ? item.peerUsername
            : earlier?.peerAccountId == person
                ? earlier?.peerUsername
                : null,
      );
    }

    final out = <Conversation>[for (final item in list) checked(item)];
    return changed ? out : list;
  }

  /// Shows what became known about the listed direct chats since they were
  /// listed: an invitation just joined says who is in it.
  void _announceDirectPeople() {
    if (_disposed) return;
    final before = _conversations;
    conversations = before;
    if (!identical(before, _conversations)) notifyListeners();
  }

  /// Remembers the chats that are shown as something else than before.
  void _noteRenamedChats() {
    for (final item in _conversations) {
      final now = (
        direct: item.isDm,
        person: item.isDm ? item.peerAccountId : null,
      );
      final before = _shownAs[item.id];
      _shownAs[item.id] = now;
      if (before != null &&
          (before.direct != now.direct ||
              (before.person != null && before.person != now.person))) {
        _renamedChats.add(item.id);
      }
    }
  }

  /// Whom the direct chat [conversationId] is shown with; null for any other
  /// conversation, and while the name it was opened under is out of date.
  String? _shownPerson(String conversationId) =>
      _renamedChats.contains(conversationId)
          ? null
          : conversations
              .where((c) => c.id == conversationId && c.isDm)
              .firstOrNull
              ?.peerAccountId;

  /// Refuses [conversation], the server's answer to a request for a chat with
  /// [accountId], unless it is with them. Nothing is changed then. [name] is
  /// that person as shown.
  Future<void> _requireDirectChatWith(
    Conversation conversation,
    String accountId, {
    String? name,
  }) async {
    DirectChatMatch? match;
    if (!conversation.isDm) {
      match = DirectChatMatch.someoneElse;
    } else {
      try {
        match = await _directChats?.claimDirectChat(
          conversation.id,
          accountId,
          listed: conversation.peerAccountId,
        );
      } on Object catch (err) {
        // What cannot be read cannot be told either.
        developer.log(
          'direct_chat_not_read ${err.runtimeType}',
          name: 'veritra.l1',
        );
        match = DirectChatMatch.unsure;
      }
    }
    if (match == null || match == DirectChatMatch.theirs) return;
    final shown = name ?? accountId;
    throw UserFacingException(
      match == DirectChatMatch.someoneElse
          ? l10n.errorDirectChatSomeoneElse(shown)
          : l10n.errorDirectChatUnsure(shown),
    );
  }
}
