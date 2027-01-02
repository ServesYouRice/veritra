// What a page of a channel's earlier posts does to posts the device already
// holds or has yet to read (docs/crypto.md, "Actions of a later page").
//
// A stream is read newest page first, so an edit, a reaction or a vote comes
// before the post it names, and before what it replaced. While a channel has
// pages left, the winning action of each account on each post is remembered
// here: what an older page says about the same thing is then known to be out
// of date, and a post that comes gets what waited for it. Kept in the
// transaction of the page, so a restart between two pages loses nothing, and
// dropped with the last page or when the group is left.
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

/// Whether the setting [name] is one that [historyScopeOf] reads.
bool saysHistoryScope(String name) =>
    name == c7MovesSetting || name.startsWith(c7ImportSetting(''));

/// Whether more earlier posts of a channel may still come.
enum HistoryScope {
  /// Nothing more comes: nothing is remembered.
  closed,

  /// A newcomer's "Load earlier posts" has pages left. They bring nothing
  /// older about a post of this stream that is here, but may about one that
  /// came with a finished move or as a copy ([HistoryAction.hasNoTime]).
  paging,

  /// A move here has pages left: the conversation takes posts of two
  /// streams, or the same page twice, so every action on a post already here
  /// is remembered too.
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

  final known = decode(moves);
  for (final move in known is List ? known : const <Object?>[]) {
    if (move is! Map ||
        move['to'] != conversationId ||
        (channelId != null && move['channel'] != channelId)) {
      continue;
    }
    if (move['wrap_key'] != null && move['imported'] != true) {
      return HistoryScope.moved;
    }
  }
  final state = decode(import);
  final cursors = state is Map ? state['cursors'] : null;
  final open = cursors is Map &&
      (channelId == null
          ? cursors.entries.any((e) => e.key != '' && e.value != null)
          : cursors[channelId] != null);
  return open ? HistoryScope.paging : HistoryScope.closed;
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
    required this.stream,
    required this.effect,
  });

  final String kind, conversationId, targetKey;
  final String? channelId;

  /// The account whose edit, reaction or vote this is; empty for a pin,
  /// which is the message's own whoever set it.
  final String actor;

  /// The server's time of the action.
  final int at;

  /// Its place among all remembered actions, no two the same: a page's own
  /// order, and an older page before a newer one.
  final int order;

  /// The stream it was read from: the conversation the channel moved from,
  /// or empty for the channel's own. Null for one that came live, which is
  /// later than every page.
  final String? stream;

  /// What it does, while its post is still to come. Null once applied: no
  /// text is kept beside the message that holds it.
  final MessageEffect? effect;

  /// [effect] as an action, or null for one that names no stored target.
  static HistoryAction? of(
    MessageEffect effect, {
    required int order,
    String? stream,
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
                stream: stream,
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

  /// What it says something about: only the last action of an account counts.
  /// But each vote has its own, for one cast after the poll closed counts for
  /// nothing ([_settlePoll]), and each reach of a delete: a moderator's may
  /// turn out not to cover the post's author where an older one does.
  String get subject => switch (effect) {
        final DeleteMessageEffect e => '$kind|$actor|${_reach(e)}',
        _ when kind == HistoryActionKind.vote => '$kind|$actor|$at',
        _ => '$kind|$actor',
      };

  static String _reach(DeleteMessageEffect delete) =>
      jsonEncode(delete.moderatorProtects?.toList()?..sort());

  /// A waiting edit or delete: worth keeping for a copy of the post from
  /// another own device (`keepUnclaimedActions`).
  bool get mayOutliveImport =>
      effect is EditMessageEffect || effect is DeleteMessageEffect;

  /// Whether its post, once here, does not show when it was done: of a
  /// reaction taken back, a vote, a close or a pin an older page could not
  /// tell that it came later.
  bool get hasNoTime => switch (effect) {
        EditMessageEffect() || DeleteMessageEffect() => false,
        ReactionEffect(:final reaction) => reaction.isEmpty,
        _ => true,
      };

  /// When the text it holds must be gone, if ever.
  int? get expiresAt => switch (effect) {
        EditMessageEffect(:final body, :final expiresAt) =>
          body.isEmpty ? null : expiresAt,
        _ => null,
      };

  /// This action without what it holds.
  HistoryAction applied() => _with(null);

  /// This edit without its text, which expired. That it replaced the text of
  /// its post stays known ([textAfterEdit]).
  HistoryAction withoutText() => _with(switch (effect) {
        final EditMessageEffect e => e.withoutText(),
        final other => other,
      });

  HistoryAction _with(MessageEffect? effect) => HistoryAction(
        kind: kind,
        conversationId: conversationId,
        channelId: channelId,
        targetKey: targetKey,
        actor: actor,
        at: at,
        order: order,
        stream: stream,
        effect: effect,
      );

  /// The order actions on one post are applied in.
  static int compare(HistoryAction a, HistoryAction b) {
    if ((a.stream == null) != (b.stream == null)) {
      return a.stream == null ? 1 : -1;
    }
    final time = a.stream == null ? 0 : a.at.compareTo(b.at);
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
          if (e.expiresAt != null) 'expires': e.expiresAt,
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
    required String? stream,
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
            expiresAt: j['expires'] as int?,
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
      stream: stream,
      effect: effect,
    );
  }
}

/// How much may be remembered: a stream says how many actions there are, so
/// neither it nor one account in it may decide how much this device stores.
/// What does not fit is not remembered: then only the times of the post's own
/// row guard it, and an action whose post is still to come is lost. Deletes
/// have a larger room of their own, since a post shows without its delete:
/// other actions take nothing of it, nor deletes of theirs.
class HistoryRoom {
  /// [used]: the actions and the characters they hold, per account, its
  /// deletes (true) apart from the rest.
  HistoryRoom(Map<(String, bool), (int, int)> used) : _used = {...used} {
    for (final MapEntry(key: (_, deletes), value: (rows, text))
        in used.entries) {
      final (allRows, allText) = _all[deletes]!;
      _all[deletes] = (allRows + rows, allText + text);
    }
  }

  static const rowLimit = 50000;
  static const deleteLimit = 100000;

  /// The characters of each of the two rooms.
  static const textLimit = 32 * 1024 * 1024;

  /// One account takes at most this part of any limit.
  static const share = 4;

  final Map<(String, bool), (int, int)> _used;
  final Map<bool, (int, int)> _all = {true: (0, 0), false: (0, 0)};

  bool take(HistoryAction action) {
    final deletes = action.kind == HistoryActionKind.delete;
    final limit = deletes ? deleteLimit : rowLimit;
    final size = action.encodeEffect()?.length ?? 0;
    final (rows, text) = _used[(action.actor, deletes)] ?? (0, 0);
    final (allRows, allText) = _all[deletes]!;
    if (allRows >= limit ||
        allText + size > textLimit ||
        rows >= limit ~/ share ||
        text + size > textLimit ~/ share) {
      return false;
    }
    _used[(action.actor, deletes)] = (rows + 1, text + size);
    _all[deletes] = (allRows + 1, allText + size);
    return true;
  }
}

/// What a page does: the effects to apply, in order, the actions to remember
/// (those still waiting for their post hold their effect) and the
/// [HistoryAction.order] of those to forget.
typedef HistoryPlan = ({
  List<MessageEffect> apply,
  List<HistoryAction> put,
  List<int> forget,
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
/// stream order, read from the conversation [movedFrom] or the channel's own.
/// [live]: an action that came live instead, which its caller applies.
///
/// Of [historyPlanKeys], [known] are the remembered actions, [senders] the
/// accounts that wrote the stored messages, [copies] those of them that came
/// from another own device, and [deleted] the targets and accounts of the
/// deletes that wait in the journal. [places] are the lowest and the highest
/// [HistoryAction.order] in use, 0 with none.
///
/// What a copy says of itself is not proven, so a delete applied to one is
/// kept for the post itself. With no [effects] the stored messages get what
/// waited for them.
///
/// Pages of one stream come newest first, so what is remembered of it wins,
/// whatever the times say; within the page the later action does. Only
/// between two streams, and for the votes before a close, the times decide. A
/// post that is here, or comes with the page, gets what is new or waited for
/// it, and its actions are kept without their content.
HistoryPlan planHistoryPage(
  List<MessageEffect> effects, {
  required Iterable<HistoryAction> known,
  required Map<String, String> senders,
  required Set<String> copies,
  required Set<(String, String)> deleted,
  required ({int low, int high}) places,
  required HistoryRoom room,
  String? movedFrom,
  bool live = false,
}) {
  final apply = <MessageEffect>[];
  final authors = <String, String>{...senders};
  final copied = <String>{...copies};
  final found = <HistoryAction>[];
  // Above every place in use for a live action, below for a page.
  var order =
      live ? max(places.high, 0) + 1 : min(places.low, 0) - effects.length;
  for (final effect in effects) {
    final action = HistoryAction.of(
      effect,
      order: order++,
      stream: live ? null : movedFrom ?? '',
    );
    if (action != null) {
      found.add(action);
      continue;
    }
    apply.add(effect);
    if (effect is InsertMessageEffect) {
      if (copied.remove(effect.key)) authors.remove(effect.key);
      authors.putIfAbsent(effect.key, () => effect.senderAccountId);
    }
  }

  final targets = <(String, String?, String), Map<String, HistoryAction>>{};
  Map<String, HistoryAction> of(HistoryAction action) =>
      targets[(action.conversationId, action.channelId, action.targetKey)] ??=
          <String, HistoryAction>{};
  final gone = <(String, String)>{...deleted};
  for (final action in known) {
    of(action)[action.subject] = action;
    if (action.kind == HistoryActionKind.delete) {
      gone.add((action.targetKey, action.actor));
    }
  }
  final before = <int>{for (final action in known) action.order};
  for (final action in found) {
    final rows = of(action);
    final previous = rows[action.subject];
    final newer = previous == null ||
        live ||
        !before.contains(previous.order) ||
        (previous.stream != null &&
            previous.stream != action.stream &&
            previous.at < action.at);
    switch (action.kind) {
      case HistoryActionKind.delete:
        // No text is kept of a post its own author deleted; an edit by
        // anyone else counts for nothing anyway.
        rows.remove('${HistoryActionKind.edit}|${action.actor}');
        gone.add((action.targetKey, action.actor));
        if (authors.containsKey(action.targetKey) &&
            !copied.contains(action.targetKey)) {
          apply.add(action.effect!);
        } else if (!live && newer) {
          rows[action.subject] = action;
        }
      case HistoryActionKind.edit:
        if (gone.contains((action.targetKey, action.actor)) || !newer) break;
        // A live one waits for its post in the journal.
        rows[action.subject] = live ? action.applied() : action;
      case HistoryActionKind.close:
        // The first close is the one that counts.
        if (previous == null ||
            (before.contains(previous.order) && action.at < previous.at)) {
          rows[action.subject] = action;
        }
      default:
        if (newer) rows[action.subject] = action;
    }
  }

  final put = <HistoryAction>[];
  final kept = <int>{};
  for (final MapEntry(key: (_, _, target), value: rows) in targets.entries) {
    final author = authors[target];
    final closed = _settlePoll(rows, author);
    for (final action in rows.values.toList()..sort(HistoryAction.compare)) {
      var row = action;
      if (action.effect case final effect? when author != null) {
        apply.add(
          closed && effect is PollVoteEffect
              ? effect.castBeforeClose()
              : effect,
        );
        if (action.kind != HistoryActionKind.delete) {
          row = action.applied();
        } else if (!copied.contains(target)) {
          continue;
        }
      }
      kept.add(row.order);
      if (!before.contains(row.order) || !identical(row, action)) put.add(row);
    }
  }
  // The newest first: an older page is what does without.
  put.sort((a, b) => b.order.compareTo(a.order));
  return (
    apply: apply,
    put: <HistoryAction>[
      for (final action in put)
        if (before.contains(action.order) || room.take(action)) action,
    ],
    forget: before.difference(kept).toList(growable: false),
  );
}

/// Leaves of [rows], what is remembered of one post, the votes that may still
/// count: each account's last one before the first close, and while the poll's
/// [author] is not known, whose close alone counts, the last one before and
/// after each. Returns whether the author closed it.
bool _settlePoll(Map<String, HistoryAction> rows, String? author) {
  if (author != null) {
    rows.removeWhere(
      (_, a) => a.kind == HistoryActionKind.close && a.actor != author,
    );
  }
  final closes = <HistoryAction>[
    for (final a in rows.values)
      if (a.kind == HistoryActionKind.close) a,
  ];
  final votes = <MapEntry<String, HistoryAction>>[
    for (final e in rows.entries)
      if (e.value.kind == HistoryActionKind.vote) e,
  ]..sort((a, b) => HistoryAction.compare(b.value, a.value));
  final last = <(String, int)>{};
  for (final MapEntry(key: subject, value: vote) in votes) {
    final after =
        closes.where((c) => HistoryAction.compare(c, vote) < 0).length;
    if ((author != null && after > 0) || !last.add((vote.actor, after))) {
      rows.remove(subject);
    }
  }
  return author != null && closes.isNotEmpty;
}

/// The text an edit leaves on its post: none once the expiry its author
/// signed has passed, as a message that comes expired is not stored. The post
/// then shows that it was edited, never the text the edit replaced.
String? textAfterEdit(String body, int? expiresAt) => expiresAt != null &&
        (body.isEmpty || expiresAt <= DateTime.now().millisecondsSinceEpoch)
    ? null
    : body;

/// The former-member mark of [target] once an edit with the mark [former] is
/// applied: an edit from a device no longer in the group marks the text it
/// leaves, and never with more trust than the post had.
Value<int?> formerMarkAfterEdit(LocalMessage target, int? former) =>
    former == null
        ? const Value.absent()
        : Value(max(former, target.c7Former ?? 0));
