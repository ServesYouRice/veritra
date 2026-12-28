import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// Copies a one-time secret and takes it off the clipboard [lifetime] later,
/// unless something else was copied meanwhile. There is one clipboard, so
/// there is one of these for the app: a newer secret always gets its own
/// full [lifetime], whichever screen copied the older one.
class SecretClipboard {
  SecretClipboard._();

  static final SecretClipboard instance = SecretClipboard._();

  static const Duration lifetime = Duration(seconds: 90);

  String? _secret;
  Timer? _timer;
  AppLifecycleListener? _resume;

  Future<void> copy(String secret) async {
    _forget();
    _secret = secret;
    await Clipboard.setData(ClipboardData(text: secret));
    if (_secret != secret) return;
    _timer?.cancel();
    _timer = Timer(lifetime, _expire);
  }

  Future<void> _expire() async {
    final secret = _secret;
    if (secret == null) return;
    String? held;
    try {
      held = (await Clipboard.getData(Clipboard.kTextPlain))?.text;
    } on PlatformException {
      held = null;
    }
    // A newer secret was copied while this one was looked at.
    if (_secret != secret) return;
    if (held == secret) {
      _forget();
      await Clipboard.setData(const ClipboardData(text: ''));
      return;
    }
    final state = WidgetsBinding.instance.lifecycleState;
    if (held != null || state == null || state == AppLifecycleState.resumed) {
      _forget();
      return;
    }
    // Android lets only the app in front read the clipboard, so look again
    // once the person is back, when the window has had time to take focus.
    _resume ??= AppLifecycleListener(
      onResume: () {
        _timer?.cancel();
        _timer = Timer(const Duration(seconds: 1), _expire);
      },
    );
  }

  void _forget() {
    _timer?.cancel();
    _timer = null;
    _resume?.dispose();
    _resume = null;
    _secret = null;
  }
}
