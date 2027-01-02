// What a page of a channel's earlier posts does to posts the device already
// holds or has yet to read (docs/crypto.md, "Actions of a later page").
//
// A stream is read newest page first, so an edit, a reaction or a vote comes
// before the post it names, and before what it replaced. While a channel has
// pages left, each action read is remembered here: what an older page says
// about the same thing is then known to be out of date, and a post that
// comes gets what waited for it. Kept in the transaction of the page, so a
// restart between two pages loses nothing, and dropped with the last page.
import 'dart:convert';
import 'dart:math';

import 'package:drift/drift.dart' show Value;

import 'encrypted_database.dart';

/// The setting that holds every channel move this device knows
/// (`crypto/c7_move.dart`).
const String c7MovesSetting = 'c7.moves';

/// The setting that holds how far a newcomer's import of a conversation has
/// come (`crypto/c7_import.dart`).
String c7ImportSetting(String conversationId) => 'c7.import.$conversationId';

/// Whether more earlier posts of a channel may still come.
enum HistoryScope {
  /// Nothing more comes: nothing is remembered.
  closed,

  /// A newcomer's "Load earlier posts" has pages left.
  paging,

  /// Pages are left and a channel moved here: the conversation takes posts
  /// of two streams, or the same page twice, so an action on a post already
  /// here is remembered too.
  moved,
}

/// The scope of [channelId] (null: the conversation's own) in
/// [conversationId], from the stored settings [moves] ([c7MovesSetting]) and
/// [import] ([c7ImportSetting]). Anything malformed reads as closed, as it
/// does to the import.
HistoryScope historyScopeOf(
  String conversationId,
  String? channelId, {
  required String? moves,
  required String? import,
}) {
  Object? decode(String? text) {
    try {
      return text == null ? null : jsonDecode(text);
    } on FormatException {
      return null;
    }
  }

  var moved = false;
  var open = false;
  final known = decode(moves);
  for (final move in known is List ? known : const <Object?>[]) {
    if (move is! Map ||
        move['to'] != conversationId ||
        (channelId != null && move['channel'] != channelId)) {
      continue;
    }
    moved = true;
    open = open || (move['wrap_key'] != null && move['imported'] != true);
  }
  final state = decode(import);
  final cursors = state is Map ? state['cursors'] : null;
  if (cursors is Map) {
    open = open ||
        (channelId == null
            ? cursors.entries.any((e) => e.key != '' && e.value != null)
            : cursors[channelId] != null);
  }
  if (!open) return HistoryScope.closed;
  return moved ? HistoryScope.moved : HistoryScope.paging;
}

/// What an action changes on its target.
abstract final class HistoryActionKind {
  static const edit = 'edit';
  static const delete = 'delete';
  static const reaction = 'reaction';
  static const vote = 'vote';
  static const close = 'close';
  static const pin = 'pin';
}

/// One remembered action.
class HistoryAction {
  const HistoryAction({
    required this.kind,
    required this.conversationId,
    required this.channelId,
    required this.targetKey,
    required this.actor,
    required this.at,
    required this.order,
    required this.live,
    required this.effect,
  });

  final String kind, conversationId, targetKey;
  final String? channelId;

  /// The account whose edit, reaction or vote this is; empty for a pin,
  /// which is the message's own whoever set it.
  final String actor;

  /// The server's time of the action.
  final int at;

  /// Its place among actions of one time: a page's own order, and an older
  /// page before a newer one.
  final int order;

  /// It did not come from a page, so it is later than every page.
  final bool live;

  /// What it does, while its post is still to come. Null once applied: no
  /// text is kept beside the message that holds it.
  final MessageEffect? effect;

  /// [effect] as an action, or null for one that names no stored target.
  static HistoryAction? of(
    MessageEffect effect, {
    required int order,
    bool live = false,
  }) {
    HistoryAction? make(
      String kind,
      String? conversationId,
      String? channelId,
      String target,
      String actor,
      int at,
    ) =>
        conversationId == null
            ? null
            : HistoryAction(
                kind: kind,
                conversationId: conversationId,
                channelId: channelId,
                targetKey: target,
                actor: actor,
                at: at,
                order: order,
                live: live,
                effect: effect,
              );
    return switch (effect) {
      final EditMessageEffect e => make(HistoryActionKind.edit,
          e.conversationId, e.channelId, e.targetKey, e.editorAccountId, e.at),
      final DeleteMessageEffect e => make(HistoryActionKind.delete,
          e.conversationId, e.channelId, e.targetKey, e.deleterAccountId, e.at),
      final ReactionEffect e => make(HistoryActionKind.reaction,
          e.conversationId, e.channelId, e.targetKey, e.reactorAccountId, e.at),
      final PollVoteEffect e => make(HistoryActionKind.vote, e.conversationId,
          e.channelId, e.targetKey, e.voterAccountId, e.at),
      final PollCloseEffect e => make(HistoryActionKind.close, e.conversationId,
          e.channelId, e.targetKey, e.closerAccountId, e.at),
      final PinMessageEffect e when e.pendingActionKey == null => make(
          HistoryActionKind.pin,
          e.conversationId,
          e.channelId,
          e.targetKey,
          '',
          e.at),
      _ => null,
    };
  }

  /// One per target, actor and kind, but every vote: one cast after the
  /// poll closed counts for nothing, and then the one before it stands.
  String get identity => jsonEncode(<Object?>[
        conversationId,
        channelId,
        targetKey,
        kind,
        actor,
        if (kind == HistoryActionKind.vote) at,
      ]);

  /// An edit or a delete: worth keeping for a copy of the post from another
  /// own device (`keepUnclaimedActions`).
  bool get mayOutliveImport =>
      kind == HistoryActionKind.edit || kind == HistoryActionKind.delete;

  bool sameSubject(HistoryAction other) =>
      kind == other.kind &&
      actor == other.actor &&
      targetKey == other.targetKey &&
      conversationId == other.conversationId &&
      channelId == other.channelId;

  HistoryAction applied() => HistoryAction(
        kind: kind,
        conversationId: conversationId,
        channelId: channelId,
        targetKey: targetKey,
        actor: actor,
        at: at,
        order: order,
        live: live,
        effect: null,
      );

  /// The order actions on one post are applied in.
  static int compare(HistoryAction a, HistoryAction b) {
    if (a.live != b.live) return a.live ? 1 : -1;
    final time = a.live ? 0 : a.at.compareTo(b.at);
    return time != 0 ? time : a.order.compareTo(b.order);
  }

  /// [effect] as stored, or null once applied.
  String? encodeEffect() {
    final Map<String, Object?> body;
    switch (effect) {
      case null:
        return null;
      case final EditMessageEffect e:
        body = <String, Object?>{
          'body': e.body,
          if (e.formatJson != null) 'format': e.formatJson,
          if (e.senderRemoved) 'removed': true,
          if (e.c7Former != null) 'former': e.c7Former,
        };
      case final DeleteMessageEffect e:
        body = <String, Object?>{
          if (e.moderatorProtects case final protects?)
            'protects': protects.toList()..sort(),
        };
      case final ReactionEffect e:
        body = <String, Object?>{
          'reaction': e.reaction,
          if (e.senderRemoved) 'removed': true,
          if (e.c7Former != null) 'former': e.c7Former,
        };
      case final PollVoteEffect e:
        body = <String, Object?>{'choices': e.choices};
      case PollCloseEffect():
        body = const <String, Object?>{};
      case final PinMessageEffect e:
        body = <String, Object?>{
          'account': e.accountId,
          'pinned': e.pinned,
          if (e.durationSeconds != null) 'seconds': e.durationSeconds,
        };
      case InsertMessageEffect() || ProfileKeyEffect():
        throw StateError('not an action');
    }
    return jsonEncode(body);
  }

  factory HistoryAction.stored({
    required String kind,
    required String conversationId,
    required String? channelId,
    required String targetKey,
    required String actor,
    required int at,
    required int order,
    required bool live,
    required String? payload,
  }) {
    MessageEffect? effect;
    if (payload != null) {
      final j = jsonDecode(payload) as Map;
      effect = switch (kind) {
        HistoryActionKind.edit => EditMessageEffect(
            targetKey: targetKey,
            editorAccountId: actor,
            body: j['body'] as String,
            at: at,
            conversationId: conversationId,
            channelId: channelId,
            formatJson: j['format'] as String?,
            senderRemoved: j['removed'] == true,
            c7Former: j['former'] as int?,
          ),
        HistoryActionKind.delete => DeleteMessageEffect(
            targetKey: targetKey,
            deleterAccountId: actor,
            at: at,
            conversationId: conversationId,
            channelId: channelId,
            moderatorProtects: (j['protects'] as List?)?.cast<String>().toSet(),
          ),
        HistoryActionKind.reaction => ReactionEffect(
            targetKey: targetKey,
            reactorAccountId: actor,
            reaction: j['reaction'] as String,
            at: at,
            conversationId: conversationId,
            channelId: channelId,
            senderRemoved: j['removed'] == true,
            c7Former: j['former'] as int?,
          ),
        HistoryActionKind.vote => PollVoteEffect(
            targetKey: targetKey,
            voterAccountId: actor,
            choices: (j['choices'] as List).cast<int>(),
            conversationId: conversationId,
            channelId: channelId,
            at: at,
          ),
        HistoryActionKind.close => PollCloseEffect(
            targetKey: targetKey,
            closerAccountId: actor,
            conversationId: conversationId,
            channelId: channelId,
            at: at,
          ),
        HistoryActionKind.pin => PinMessageEffect(
            conversationId: conversationId,
            targetKey: targetKey,
            accountId: j['account'] as String,
            at: at,
            pinned: j['pinned'] as bool,
            durationSeconds: j['seconds'] as int?,
            channelId: channelId,
          ),
        _ => throw const FormatException('unknown history action'),
      };
    }
    return HistoryAction(
      kind: kind,
      conversationId: conversationId,
      channelId: channelId,
      targetKey: targetKey,
      actor: actor,
      at: at,
      order: order,
      live: live,
      effect: effect,
    );
  }
}

/// What a page does: the effects to apply, in order, and the actions to
/// remember (those still waiting for their post hold their effect).
typedef HistoryPlan = ({
  List<MessageEffect> apply,
  List<HistoryAction> actions,
});

/// The keys [effects] name: posts they insert and targets of their actions.
Set<String> historyPlanKeys(List<MessageEffect> effects) => <String>{
      for (final effect in effects)
        if (effect is InsertMessageEffect)
          effect.key
        else if (HistoryAction.of(effect, order: 0) case final action?)
          action.targetKey,
    };

/// Plans a page: [effects] are its posts, oldest first, then its actions in
/// stream order. [known] are the remembered actions and [present] the stored
/// messages of [historyPlanKeys]; [firstOrder] is below every order in use.
///
/// An action is left out when a remembered one on the same subject is as new
/// or newer: pages come newest first, so at equal times the older page
/// loses, and a page read again changes nothing. Within the page the later
/// one wins. Votes on a poll still to come are all kept, in order. A post
/// that comes with the page then gets what waited for it.
HistoryPlan planHistoryPage(
  List<MessageEffect> effects, {
  required Iterable<HistoryAction> known,
  required Set<String> present,
  required int firstOrder,
}) {
  final before = <String, List<HistoryAction>>{};
  for (final action in known) {
    (before[action.targetKey] ??= <HistoryAction>[]).add(action);
  }
  final arriving = <String>{
    for (final effect in effects)
      if (effect is InsertMessageEffect && !present.contains(effect.key))
        effect.key,
  };
  final apply = <MessageEffect>[];
  final actions = <String, HistoryAction>{};
  var order = firstOrder;
  for (final effect in effects) {
    final action = HistoryAction.of(effect, order: order++);
    if (action == null) {
      apply.add(effect);
      continue;
    }
    final target = action.targetKey;
    final held = present.contains(target);
    final older = before[target] ?? const <HistoryAction>[];
    final every = action.kind == HistoryActionKind.delete ||
        (action.kind == HistoryActionKind.vote && !held);
    final known = every
        ? older.any((a) => a.identity == action.identity)
        : older.any(
            (a) => a.sameSubject(action) && (a.live || a.at >= action.at),
          );
    if (known) continue;
    final here = held || arriving.contains(target);
    final identity = action.identity;
    actions.remove(identity);
    actions[identity] = here ? action.applied() : action;
    if (here) apply.add(effect);
  }
  for (final target in arriving) {
    final waiting = <HistoryAction>[
      for (final action in before[target] ?? const <HistoryAction>[])
        if (action.effect != null) action,
    ]..sort(HistoryAction.compare);
    for (final action in waiting) {
      apply.add(action.effect!);
      actions[action.identity] = action.applied();
    }
  }
  return (apply: apply, actions: actions.values.toList(growable: false));
}

/// The former-member mark of [target] once [edit] is applied: an edit from a
/// device no longer in the group marks the text it leaves, and never with
/// more trust than the post had.
Value<int?> formerMarkAfterEdit(LocalMessage target, EditMessageEffect edit) {
  final mark = edit.c7Former;
  return mark == null
      ? const Value.absent()
      : Value(max(mark, target.c7Former ?? 0));
}
