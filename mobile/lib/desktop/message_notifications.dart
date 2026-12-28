import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../core/app_state.dart';
import '../core/models.dart';
import '../push/message_notice_policy.dart';
import '../features/chat/chat_list_screen.dart' show conversationTitle;
import '../l10n/app_localizations.dart';
import '../ui/about.dart';
import '../storage/profile_scope.dart';
import 'desktop_shell.dart';

/// Where the notification choice is kept. A device preference like the
/// appearance: it survives sign-out and holds no message content.
abstract class NotificationSettingsStore {
  /// The saved choice, or null when none was ever saved. Throws when the
  /// store cannot be read: that is not the same as "never saved", because an
  /// unknown choice must not be treated as "show previews".
  Future<bool?> loadHidePreview();
  Future<void> saveHidePreview(bool value);
}

class SecureNotificationSettingsStore implements NotificationSettingsStore {
  SecureNotificationSettingsStore({
    FlutterSecureStorage? storage,
    ProfileScope scope = const ProfileScope(),
  })  : _key = scope.secureKey('notifications.hide_preview.v1'),
        _isPrimary = scope.isPrimary,
        _storage = storage ??
            const FlutterSecureStorage(
              mOptions: MacOsOptions(usesDataProtectionKeychain: false),
            );

  /// The primary slot's name, kept byte for byte (B7).
  static const key = 'veritra.notifications.hide_preview.v1';

  final String _key;
  final bool _isPrimary;

  final FlutterSecureStorage _storage;

  @override
  Future<bool?> loadHidePreview() async {
    var value = await _storage.read(key: _key);
    if (value == null && !_isPrimary) {
      // Copy once, then each account owns its preference. A failed read or
      // write leaves previews hidden through NotificationSettings.load.
      value = await _storage.read(key: key) ?? 'false';
      await _storage.write(key: _key, value: value);
      if (await _storage.read(key: _key) != value) {
        throw StateError('notification preference storage failed');
      }
    }
    return value == null ? null : value == 'true';
  }

  @override
  Future<void> saveHidePreview(bool value) async {
    try {
      await _storage.write(key: _key, value: value.toString());
    } catch (_) {
      // The choice still applies for this run.
    }
  }
}

class MemoryNotificationSettingsStore implements NotificationSettingsStore {
  MemoryNotificationSettingsStore([this.hidePreview]);

  bool? hidePreview;

  @override
  Future<bool?> loadHidePreview() async => hidePreview;

  @override
  Future<void> saveHidePreview(bool value) async => hidePreview = value;
}

/// Whether a notification may show message text. The preview is shown until
/// the person hides it, but only once the saved choice is known: before it
/// has loaded, and for the whole run when the store cannot be read, a
/// notification carries no message text.
class NotificationSettings extends ChangeNotifier {
  NotificationSettings(this._store);

  final NotificationSettingsStore _store;
  bool _hidePreview = false;
  bool _changed = false;
  bool _loaded = false;
  bool _disposed = false;

  /// The choice the settings screen shows.
  bool get hidePreview => _hidePreview;

  /// Whether a notification may carry message text: the saved choice was
  /// read (or the person chose in this run) and it is not "hide".
  bool get previewAllowed => (_loaded || _changed) && !_hidePreview;

  /// Reads the saved choice. A choice made before the read finishes wins. A
  /// read that fails leaves the choice unknown, which hides previews.
  Future<void> load() async {
    final bool? saved;
    try {
      saved = await _store.loadHidePreview();
    } catch (_) {
      return;
    }
    if (_disposed) return;
    _loaded = true;
    if (saved == null || _changed || saved == _hidePreview) return;
    _hidePreview = saved;
    notifyListeners();
  }

  Future<void> setHidePreview(bool value) async {
    _changed = true;
    if (value != _hidePreview) {
      _hidePreview = value;
      notifyListeners();
    }
    await _store.saveHidePreview(value);
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

/// Makes the notification settings reachable from the settings screen.
class NotificationSettingsScope
    extends InheritedNotifier<NotificationSettings> {
  const NotificationSettingsScope({
    required NotificationSettings settings,
    required super.child,
    super.key,
  }) : super(notifier: settings);

  static NotificationSettings? maybeOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<NotificationSettingsScope>()
      ?.notifier;
}

/// Raises a desktop notification for a message that was decrypted and stored
/// on this device while the window is not in front. The text is built here,
/// from the local record; nothing is sent to the server for it.
class MessageNotifier {
  MessageNotifier({
    required this.state,
    required this.shell,
    required this.notifier,
    required this.settings,
    required this.l10n,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  final AppState state;
  final DesktopShell shell;
  final DesktopNotifier notifier;
  final NotificationSettings settings;

  /// The strings for the device language, read when a notification is built.
  final AppLocalizations Function() l10n;
  final DateTime Function() _now;

  /// Older messages come from catching up after being offline, not from a
  /// message arriving now.
  static const freshness = Duration(minutes: 10);
  static const _maxPerBatch = 3;
  static const _previewLimit = 140;

  final Set<String> _announced = <String>{};

  /// Bumped by [attach] and [detach]; work that started under an earlier
  /// value is dropped.
  int _generation = 0;

  void attach() {
    _generation++;
    state.onMessagesPublished = _onPublished;
  }

  void detach() {
    _generation++;
    if (state.onMessagesPublished == _onPublished) {
      state.onMessagesPublished = null;
    }
  }

  void _onPublished(List<ReceivedMessageEnvelope> envelopes) {
    unawaited(handle(envelopes).catchError((Object _) {}));
  }

  Future<void> handle(List<ReceivedMessageEnvelope> envelopes) async {
    final session = state.session;
    if (session == null || state.sessionEnding) return;
    // The text below belongs to this session. If the notifier is detached or
    // the account or device changes while this call waits, nothing is shown.
    final generation = _generation;
    // A sign-out keeps `session` set for several awaits; it counts as ended
    // from its first step.
    final sessionEnds = state.sessionEndGeneration;
    bool current() {
      final active = state.session;
      return generation == _generation &&
          sessionEnds == state.sessionEndGeneration &&
          !state.sessionEnding &&
          active != null &&
          active.accountId == session.accountId &&
          active.deviceId == session.deviceId;
    }

    final candidates = <String,
        ({ReceivedMessageEnvelope envelope, String text, bool mentioned})>{};
    for (final envelope in envelopes) {
      final local =
          state.historyFor(envelope.conversationId).forEnvelope(envelope);
      final candidate = messageNoticeCandidate(
        session: session,
        envelope: envelope,
        message: local,
        now: _now(),
        // The server hides a blocked account's identified messages, never its
        // sealed ones: with no block list read yet, those stay quiet.
        blocked: state.isBlocked(envelope.senderAccountId) ||
            (envelope.sealed && !state.blocksKnown),
        conversationAccepted: state.conversationOpen(envelope.conversationId),
        freshness: freshness,
      );
      if (candidate == null) continue;
      final mentioned = candidate.allowedWhenMuted(
        mentionsInMutedChats: state.mentionsInMutedChats,
      );
      if (!_announced.add(envelope.id)) continue;
      // One notification per conversation: the newest message.
      final previous = candidates[envelope.conversationId];
      if (previous == null ||
          (mentioned && !previous.mentioned) ||
          (mentioned == previous.mentioned &&
              envelope.createdAt.isAfter(previous.envelope.createdAt))) {
        candidates[envelope.conversationId] = (
          envelope: envelope,
          text: candidate.concealsSpoiler
              ? l10n().w8HiddenSpoiler
              : candidate.text,
          mentioned: mentioned,
        );
      }
    }
    if (candidates.isEmpty) return;
    if (await shell.isWindowActive()) return;
    if (!current()) return;

    var shown = 0;
    for (final entry in candidates.entries) {
      if (shown >= _maxPerBatch) break;
      // The mute flag lives on the server and is read per conversation. If it
      // cannot be read, stay quiet rather than notify for a muted chat.
      final muteKnown = await state.loadConversationMuted(entry.key);
      if (!current()) return;
      if (!muteKnown) continue;
      if (state.isMuted(entry.key) && !entry.value.mentioned) continue;
      final strings = l10n();
      if (!settings.previewAllowed) {
        await notifier.show(
          title: veritraProductName,
          body: strings.notificationNewMessage,
          stillWanted: current,
        );
      } else {
        final conversation = state.conversations
            .where((item) => item.id == entry.key)
            .firstOrNull;
        await notifier.show(
          title: conversation == null
              ? veritraProductName
              : conversationTitle(strings, conversation),
          body: _preview(entry.value.text),
          stillWanted: current,
        );
      }
      shown++;
    }
  }

  static String _preview(String text) {
    final flat = text.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (flat.runes.length <= _previewLimit) return flat;
    return '${String.fromCharCodes(flat.runes.take(_previewLimit))}…';
  }
}
