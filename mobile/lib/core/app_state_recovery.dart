part of 'app_state.dart';

// K0 recovery enrollment on the client (docs/designs/K0-recovery-enrollment.md):
// R3, setting the account's recovery key, and R4, recovering the account on
// a new device after every device was lost, plus the notices an existing
// device shows. Recovery key entropy is wiped as soon as it is used; no key,
// password, token or device secret is ever logged.

/// Settings in the encrypted local metadata. None is in a backup (D71). The
/// waiting claim itself is the device's pending enrollment (schema 17).
const String _recoveryFollowUpSetting = 'k0.recovery_follow_up';

/// U23: whether the follow-up began with the restore step, scoped to the
/// account and device like the follow-up ('1' or '0'). A separate setting,
/// so the follow-up's own three-part value stays readable by earlier builds
/// (a fourth part would make them drop the follow-up and open the chats).
const String _recoveryFollowUpRestoreSetting = 'k0.recovery_follow_up_restore';
const String _passwordLeakSetting = 'k0.password_leak_day';
const String _passwordLeakDismissedSetting = 'k0.password_leak_dismissed';

/// Marks this device as one a completed recovery enrolled, for K0 step 8.
/// Scoped to the account and device, like the follow-up.
const String _recoveredDeviceSetting = 'k0.recovered_device';

/// A leak warning from a day further back than this is history (a sync from
/// cursor 0 replays old events), not news.
const Duration _passwordLeakNoticeWindow = Duration(days: 7);

/// Polls of a waiting claim: hourly, and once soon after `ready_at`.
const Duration _recoveryPollInterval = Duration(hours: 1);

/// The steps a recovered device takes before its chats open (design,
/// client flow step 6). The device has been through recovery because the
/// password and recovery key may both be known to someone else, so both are
/// replaced. [recoveryKey] includes proving the password again (completion
/// never grants recent authentication).
///
/// K1-4 puts [restore] first: the lost devices' backups open with the old
/// recovery key, which the user still holds and the next step replaces. After
/// the swap those copies could no longer be restored (the server keeps a
/// revoked device's copy 90 days as a second guard).
enum RecoveryFollowUpStep { restore, recoveryKey, password }

/// What saving or cancelling a recovery setting found, when it did not
/// simply fail (the error is then under [Ops.recoveryKey] or
/// [Ops.accountRecovery]).
enum RecoveryActionResult { done, needsRecentAuth, alreadyEnded, failed }

/// U37: what "Check my key" found for a key the person saved earlier.
enum SavedRecoveryKeyCheck {
  /// The typed key is the account's current recovery key. It says nothing
  /// about the password or the server address a recovery also needs.
  current,

  /// A valid recovery key, but not the account's current one: most likely
  /// an older key that was replaced since.
  notCurrent,

  /// Not a recovery key at all: a typo, or a character missing or extra.
  notAKey,

  /// No answer: the server could not be reached just now, recovery is off,
  /// the account has no key, or this build cannot check.
  unknown,
}

/// A newly generated recovery key while it is shown and confirmed. [dispose]
/// wipes the entropy; the display string cannot be wiped and is dropped
/// with the screen.
class RecoveryKeyDraft {
  RecoveryKeyDraft._(this._entropy, this.display);

  final Uint8List _entropy;

  /// The canonical 52-character display.
  final String display;

  bool _disposed = false;

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _entropy.fillRange(0, _entropy.length, 0);
  }
}

extension AccountRecoveryActions on AppState {
  /// Whether this build can set a recovery key or recover an account: only
  /// with the native engine. [UnavailableCryptoService] never qualifies
  /// (`PM_CRYPTO_UNAVAILABLE`).
  bool get recoveryAvailable =>
      cryptoService is RecoveryCryptoService &&
      cryptoService is! UnavailableCryptoService &&
      _mlsCrypto != null;

  RecoveryCryptoService get _recoveryCrypto {
    if (cryptoService case final RecoveryCryptoService crypto
        when recoveryAvailable) {
      return crypto;
    }
    throw UserFacingException(l10n.recoveryUnavailableHere);
  }

  /// The leak warning to show (D79), or null.
  String? get passwordLeakWarningDay => _passwordLeakDay;

  // ---------------------------------------------------------------- R3 ---

  /// Reads the account's recovery key status. It never throws: a failure
  /// keeps the last status. Returns whether [recoveryKeyStatus] now holds a
  /// status read just now for the signed-in session.
  Future<bool> refreshRecoveryKeyStatus() async {
    final current = session;
    final client = api;
    if (current == null || client == null || current.token.isEmpty) {
      return false;
    }
    final generation = _sessionGeneration;
    try {
      final status = await client.recoveryKeyStatus(current.token);
      if (!_refreshOwned(current, generation)) return false;
      recoveryKeyStatus = status;
      notifyListeners();
      // A server with recovery off cannot take a new key; the password
      // change is still required.
      if (!status.available &&
          recoveryFollowUp == RecoveryFollowUpStep.recoveryKey) {
        await _saveRecoveryFollowUp(RecoveryFollowUpStep.password);
      }
      return true;
    } catch (_) {
      // Offline or an older server: the settings tile says it is unknown.
      return false;
    }
  }

  /// Ends the restore step of the forced follow-up: after a restore, or an
  /// explicit skip (the screen warns that older backups become unusable once
  /// the key is replaced). The next step is the new recovery key. Safe to
  /// call twice, and when no restore step is open.
  Future<void> finishRecoveryRestoreStep() async {
    if (recoveryFollowUp != RecoveryFollowUpStep.restore) return;
    await _saveRecoveryFollowUp(RecoveryFollowUpStep.recoveryKey);
  }

  /// U23: whether this follow-up has the restore step. It is fixed when the
  /// recovery finishes, so the step counter does not change under the user
  /// when [k1RestoreSupported] differs later (another build after an update).
  /// A follow-up from an earlier build, which stored nothing, falls back to
  /// what this build offers.
  bool get recoveryFollowUpIncludesRestore =>
      recoveryFollowUp == RecoveryFollowUpStep.restore ||
      (_recoveryFollowUpWithRestore ?? k1RestoreSupported);

  /// U23: whether the follow-up may go back from the recovery key step to
  /// the restore step. Only there: before the key is replaced nothing
  /// one-time has happened, so the restore can still be done or skipped
  /// again. The restore step is the first (what came before it, the
  /// recovery itself, cannot be undone), and the password step comes after
  /// the key was replaced on the server and wiped here: going back from it
  /// could only mean replacing the key again. This build must also be able
  /// to restore, or going back would lead nowhere.
  bool get canGoBackToRecoveryRestore =>
      recoveryFollowUp == RecoveryFollowUpStep.recoveryKey &&
      recoveryFollowUpIncludesRestore &&
      k1RestoreSupported &&
      !isBusy(Ops.recoveryKey);

  /// U23: goes back from the recovery key step to the restore step, when
  /// [canGoBackToRecoveryRestore]. It waits behind a key save in flight and
  /// checks again, so a save that finished moves on to the password and is
  /// never followed by a second key. Returns whether it went back.
  Future<bool> backToRecoveryRestoreStep() async {
    final current = session;
    if (current == null) return false;
    var moved = false;
    await _enqueueSessionTransition(() async {
      if (!identical(session, current) || !canGoBackToRecoveryRestore) return;
      await _saveRecoveryFollowUp(RecoveryFollowUpStep.restore);
      moved = true;
    });
    return moved;
  }

  /// A fresh recovery key to show. The caller disposes it.
  Future<RecoveryKeyDraft> createRecoveryKeyDraft() async {
    final crypto = _recoveryCrypto;
    final entropy = await crypto.generateRecoveryKey();
    try {
      return RecoveryKeyDraft._(
        entropy,
        await crypto.encodeRecoveryKey(entropy),
      );
    } catch (_) {
      entropy.fillRange(0, entropy.length, 0);
      rethrow;
    }
  }

  /// Whether [typed] is the key of [draft]. The typed text is decoded and
  /// compared as bytes, in constant time, and the decoded copy is wiped.
  Future<bool> recoveryKeyMatches(RecoveryKeyDraft draft, String typed) async {
    if (draft._disposed) return false;
    final Uint8List decoded;
    try {
      decoded = await _recoveryCrypto.decodeRecoveryKey(
        normalizeRecoveryKeyInput(typed),
      );
    } catch (_) {
      return false;
    }
    try {
      return _constantTimeBytesEqual(decoded, draft._entropy);
    } finally {
      decoded.fillRange(0, decoded.length, 0);
    }
  }

  /// U37: "Check my key" for a key saved earlier. [typed] is decoded and
  /// its key id derived on this device, then compared in constant time with
  /// the id of the account's current key from a status read made now. The
  /// key and anything derived from it never leave the device, so the server
  /// gains no way to test guesses; and the id was already the device's to
  /// read. A status kept from earlier is never used: the key may have been
  /// replaced from another device since, and a wrong "this is your key"
  /// could make someone throw away the paper that works. The device's K1
  /// copy of the key id goes stale the same way, so it is not used either.
  Future<SavedRecoveryKeyCheck> checkSavedRecoveryKey(String typed) async {
    final current = session;
    if (current == null || !recoveryAvailable) {
      return SavedRecoveryKeyCheck.unknown;
    }
    final crypto = _recoveryCrypto;
    if (!await refreshRecoveryKeyStatus() || !identical(session, current)) {
      return SavedRecoveryKeyCheck.unknown;
    }
    final status = recoveryKeyStatus;
    final accountRkId = status?.rkId;
    if (status == null ||
        !status.available ||
        !status.configured ||
        accountRkId == null) {
      return SavedRecoveryKeyCheck.unknown;
    }
    final Uint8List entropy;
    try {
      entropy = await crypto.decodeRecoveryKey(
        normalizeRecoveryKeyInput(typed),
      );
    } catch (_) {
      return SavedRecoveryKeyCheck.notAKey;
    }
    final bool same;
    try {
      final values = await crypto.deriveRecoveryKey(entropy);
      try {
        same = _constantTimeBytesEqual(values.rkId, accountRkId);
      } finally {
        values.rkPub.fillRange(0, values.rkPub.length, 0);
      }
    } catch (_) {
      return SavedRecoveryKeyCheck.unknown;
    } finally {
      entropy.fillRange(0, entropy.length, 0);
    }
    if (!identical(session, current)) return SavedRecoveryKeyCheck.unknown;
    return same
        ? SavedRecoveryKeyCheck.current
        : SavedRecoveryKeyCheck.notCurrent;
  }

  /// Sets [draft] as the account's recovery key, replacing any earlier one
  /// (which also cancels a waiting recovery). Returns
  /// [RecoveryActionResult.needsRecentAuth] when the server asks for the
  /// password again first.
  Future<RecoveryActionResult> saveRecoveryKey(RecoveryKeyDraft draft) async {
    var needsRecentAuth = false;
    var stored = false;
    final ok = await _runScoped(Ops.recoveryKey, () async {
      final current = session;
      final client = api;
      if (current == null || client == null || draft._disposed) {
        throw UserFacingException(l10n.errorRelinkRequired);
      }
      // U23: Back ran first (it was queued before this save) and the
      // follow-up is on the restore step again. The save must not replace
      // the key behind a screen that no longer shows it.
      if (recoveryFollowUp == RecoveryFollowUpStep.restore) {
        throw UserFacingException(l10n.recoveryKeyStepMovedBack);
      }
      // Review 2026-12-12: a recovered device signs the new key's version
      // itself, so its own recovery version must land first.
      await _retryRecoveryDeviceList();
      final values = await _recoveryCrypto.deriveRecoveryKey(draft._entropy);
      try {
        final status = await _putRecoveryKeyWithDeviceList(
          client,
          current,
          values,
        );
        if (!identical(session, current)) return;
        recoveryKeyStatus = status;
        // K1: the key was typed on this device, so it keeps rk_pub and
        // backs up from now on, starting at once.
        if (k1BackupSupported && status.available) {
          await _storeK1Key(values.rkPub, values.rkId);
          stored = true;
        }
      } on ApiException catch (err) {
        if (err.serverCode == 'recent_auth_required') {
          needsRecentAuth = true;
          return;
        }
        rethrow;
      } finally {
        values.rkPub.fillRange(0, values.rkPub.length, 0);
      }
      if (recoveryFollowUp == RecoveryFollowUpStep.recoveryKey) {
        await _saveRecoveryFollowUp(RecoveryFollowUpStep.password);
      }
    });
    if (needsRecentAuth) return RecoveryActionResult.needsRecentAuth;
    // A refusal may mean this device is still off its list: the follow-up
    // then asks for the old key ([recoveryListNeedsRetype]).
    if (!ok) unawaited(_refreshOwnListState().catchError((Object _) {}));
    if (ok && stored) unawaited(runK1BackupIfDue(force: true));
    return ok ? RecoveryActionResult.done : RecoveryActionResult.failed;
  }

  // -------------------------------------------- Notices on other devices ---

  /// Cancels a waiting recovery of this account from this signed-in device
  /// (needs recent auth).
  Future<RecoveryActionResult> cancelAccountRecoveryRequest(
    String requestId,
  ) async {
    var needsRecentAuth = false;
    var alreadyEnded = false;
    final ok = await _runScoped(Ops.accountRecovery, () async {
      final current = session;
      final client = api;
      if (current == null || client == null) {
        throw UserFacingException(l10n.errorRelinkRequired);
      }
      try {
        await client.cancelAccountRecovery(current.token, requestId);
      } on ApiException catch (err) {
        if (err.serverCode == 'recent_auth_required') {
          needsRecentAuth = true;
          return;
        }
        // Already gone (completed, cancelled, expired or replaced by a
        // newer claim): say so and show what is. A bare 404 from something
        // in front of the server proves none of that.
        final code = err.serverCode;
        if (err.statusCode != 410 &&
            code != 'not_found' &&
            code != 'recovery_cancelled') {
          rethrow;
        }
        alreadyEnded = true;
      }
      final status = recoveryKeyStatus;
      if (status != null && status.pending?.id == requestId) {
        recoveryKeyStatus = RecoveryKeyStatus(
          available: status.available,
          configured: status.configured,
          setAt: status.setAt,
          publicOrigin: status.publicOrigin,
        );
      }
      if (alreadyEnded) {
        await refreshRecoveryKeyStatus();
      } else {
        unawaited(refreshRecoveryKeyStatus());
      }
    });
    if (needsRecentAuth) return RecoveryActionResult.needsRecentAuth;
    if (ok && alreadyEnded) return RecoveryActionResult.alreadyEnded;
    return ok ? RecoveryActionResult.done : RecoveryActionResult.failed;
  }

  /// Hides the leak warning until the next one.
  Future<void> dismissPasswordLeakWarning() async {
    final day = _passwordLeakDay;
    final current = session;
    if (day == null) return;
    _passwordLeakDay = null;
    notifyListeners();
    if (current == null) return;
    try {
      await localStore.saveSetting(
        _passwordLeakDismissedSetting,
        '${_leakScope(current)}$day',
      );
    } catch (_) {
      // Shown again after a restart; harmless.
    }
  }

  // --------------------------------------------------------------- R4 ---

  /// Starts recovering the account of [username] on this device: decodes
  /// the recovery key (before any network call), reserves, claims with the
  /// password and the recovery proof, and keeps the claim for the wait.
  /// Returns false with the error under [Ops.accountRecovery].
  Future<bool> startAccountRecovery({
    required String baseUrl,
    required String username,
    required String password,
    required String recoveryKey,
  }) =>
      _runRecovery(() async {
        final crypto = _recoveryCrypto;
        if (session != null) {
          throw UserFacingException(l10n.recoverySignedInAlready);
        }
        if (pendingAccountRecovery != null) {
          throw UserFacingException(l10n.recoveryAlreadyPending);
        }
        // A stored enrollment the app did not load would refuse the claim
        // only after the server took it, so it is settled before any
        // network call: a readable claim is shown, an unreadable one is
        // dropped, and another kind (a device link) refuses.
        final stored = await _storedAccountRecovery();
        if (stored.claim != null) {
          pendingAccountRecovery = stored.claim;
          notifyListeners();
          _scheduleRecoveryPoll();
          throw UserFacingException(l10n.recoveryAlreadyPending);
        }
        if (stored.otherKind) {
          throw UserFacingException(l10n.recoveryDeviceLinkInProgress);
        }
        final Uint8List entropy;
        try {
          entropy = await crypto.decodeRecoveryKey(
            normalizeRecoveryKeyInput(recoveryKey),
          );
        } catch (_) {
          throw UserFacingException(l10n.recoveryKeyUnreadable);
        }
        var enrolling = false;
        try {
          _replaceApi(baseUrl);
          final client = api!;
          // The origin the proof names, byte for byte: the canonical
          // https://host[:port] this app talks to, which is what the server's
          // PRIVATE_MESSENGER_PUBLIC_ORIGIN must be.
          final origin = client.baseUrl;
          final reservation =
              await client.reserveAccountRecovery(username.trim());
          enrolling = true;
          final credential = await cryptoService.createEnrollmentCredential(
            reservation,
          );
          final signature = await crypto.signRecoveryProof(
            entropy: entropy,
            challenge: reservation.challenge,
            signingKey: credential.signingKey,
            keyPackage: credential.deviceKeyPackage,
            origin: origin,
          );
          // L1 (D94 question 1): the seed that signs the recovery version
          // stays sealed in the waiting identity; it never leaves Rust.
          await _listCrypto?.holdRecoveryListSeed(entropy);
          final sealed = await crypto.sealPendingEnrollment();
          final AccountRecoveryClaim claim;
          try {
            claim = await client.claimAccountRecovery(
              enrollment: reservation,
              password: password,
              deviceName: config.deviceName,
              credential: credential,
              recoverySignature: signature,
            );
          } on ApiException catch (err) {
            if (err.statusCode == 401) {
              throw UserFacingException(l10n.recoveryClaimRefused);
            }
            rethrow;
          }
          final pending = PendingAccountRecovery(
            origin: origin,
            username: username.trim(),
            accountId: reservation.accountId,
            deviceId: reservation.deviceId,
            deviceName: config.deviceName,
            requestId: claim.requestId,
            claimToken: claim.claimToken,
            deviceSecret: claim.deviceSecret,
            readyAt: claim.readyAt,
            mlsState: sealed,
          );
          await localStore.savePendingEnrollment(pending.toEnrollment());
          enrolling = false;
          pendingAccountRecovery = pending;
          _scheduleRecoveryPoll();
        } finally {
          entropy.fillRange(0, entropy.length, 0);
          if (enrolling) {
            try {
              await crypto.abandonPendingEnrollment();
            } catch (_) {}
          }
        }
      });

  /// Asks the server about the waiting claim now. Completes it when ready.
  Future<bool> checkAccountRecovery() => _runRecovery(_pollAccountRecovery);

  /// Finishes a claim whose session answer was lost: the server already
  /// enrolled this device, so it signs in with the password and the
  /// claim's device secret.
  Future<bool> finishAccountRecoveryWithPassword(String password) =>
      _runRecovery(() async {
        final pending = pendingAccountRecovery;
        if (pending == null || !pending.needsLogin) return;
        final client = _recoveryClient(pending);
        final Session signedIn;
        try {
          signedIn = await client.login(
            username: pending.username,
            password: password,
            deviceId: pending.deviceId,
            deviceSecret: pending.deviceSecret,
          );
        } on ApiException catch (err) {
          if (err.statusCode == 401) {
            throw UserFacingException(l10n.apiErrorInvalidCredentials);
          }
          rethrow;
        }
        await _finishRecoveredSession(pending, signedIn);
      });

  /// Drops the waiting claim on this device. The server's request expires
  /// on its own; only a signed-in device can cancel it there.
  ///
  /// Runs in the session-transition queue, after any poll in flight: a
  /// claim that completed meanwhile (its token is single-use, or it now
  /// needs a login with the claim's device secret) or a newer claim than
  /// [requestId] is kept, never wiped.
  Future<void> abandonAccountRecovery({String? requestId}) =>
      _enqueueSessionTransition(() async {
        final pending = pendingAccountRecovery;
        // A claim the server completed (its answer lost) needs the device
        // secret to log in, and the old devices are already revoked.
        if (pending == null || session != null || pending.needsLogin) return;
        if (requestId != null && pending.requestId != requestId) return;
        await _abandonAccountRecoveryNow();
      });

  /// [abandonAccountRecovery] for callers already in the queue.
  Future<void> _abandonAccountRecoveryNow() async {
    _recoveryPollTimer?.cancel();
    _recoveryPollTimer = null;
    final pending = pendingAccountRecovery;
    pendingAccountRecovery = null;
    notifyListeners();
    try {
      await localStore.deletePendingEnrollment(
        kind: PendingEnrollment.kindAccountRecovery,
        deviceId: pending?.deviceId,
      );
    } catch (_) {}
    if (cryptoService case final RecoveryCryptoService crypto) {
      try {
        await crypto.abandonPendingEnrollment();
      } catch (_) {}
    }
  }

  /// Recovery steps without a session: like [_runScoped], but a 401 never
  /// clears a session (there is none; a restored account's history stays).
  Future<bool> _runRecovery(Future<void> Function() body) async {
    var succeeded = false;
    await _enqueueSessionTransition(() async {
      const op = Ops.accountRecovery;
      _busyOps.add(op);
      _opErrors.remove(op);
      notifyListeners();
      try {
        await body();
        succeeded = true;
      } catch (err) {
        _opErrors[op] = describeError(err, l10n);
      } finally {
        _busyOps.remove(op);
        notifyListeners();
      }
    });
    return succeeded;
  }

  ApiClient _recoveryClient(PendingAccountRecovery pending) {
    final current = api;
    if (current != null && current.baseUrl == pending.origin) return current;
    _replaceApi(pending.origin);
    if (api!.baseUrl != pending.origin) {
      throw StateError('Recovery server was substituted');
    }
    return api!;
  }

  Future<void> _pollAccountRecovery() async {
    final pending = pendingAccountRecovery;
    if (pending == null || pending.needsLogin || session != null) return;
    final client = _recoveryClient(pending);
    final AccountRecoveryStatus status;
    try {
      status = await client.accountRecoveryStatus(
        pending.requestId,
        pending.claimToken,
      );
    } on ApiException catch (err) {
      final code = err.serverCode;
      if (err.statusCode == 410 ||
          code == 'not_found' ||
          code == 'recovery_cancelled') {
        // Cancelled by the account's owner, by a password or recovery key
        // change, replaced by a newer claim, or expired. A bare 404 (a
        // proxy, not this server) proves none of that: the claim stays.
        await _abandonAccountRecoveryNow();
        throw UserFacingException(l10n.recoveryRequestEnded);
      }
      if (err.statusCode == 401) {
        throw UserFacingException(l10n.recoveryRequestEnded);
      }
      rethrow;
    } finally {
      _scheduleRecoveryPoll();
    }
    if (!identical(pendingAccountRecovery, pending)) return;
    switch (status.phase) {
      case AccountRecoveryPhase.waiting:
        final readyAt = status.readyAt;
        if (readyAt != null && readyAt != pending.readyAt) {
          final next = pending.copyWith(readyAt: readyAt);
          await localStore.savePendingEnrollment(next.toEnrollment());
          pendingAccountRecovery = next;
          _scheduleRecoveryPoll();
        }
      case AccountRecoveryPhase.completedWithoutToken:
        if (status.accountId != pending.accountId ||
            status.deviceId != pending.deviceId) {
          throw StateError('Recovery identity was substituted');
        }
        final next = pending.copyWith(needsLogin: true);
        await localStore.savePendingEnrollment(next.toEnrollment());
        pendingAccountRecovery = next;
        _recoveryPollTimer?.cancel();
        _recoveryPollTimer = null;
      case AccountRecoveryPhase.completed:
        if (status.accountId != pending.accountId ||
            status.deviceId != pending.deviceId) {
          throw StateError('Recovery identity was substituted');
        }
        await _finishRecoveredSession(
          pending,
          Session(
            baseUrl: pending.origin,
            token: status.token!,
            accountId: status.accountId,
            deviceId: status.deviceId,
            username: status.username ?? pending.username,
            deviceSecret: pending.deviceSecret,
            role: status.role,
          ),
        );
    }
  }

  /// Saves the recovered device's session, as [completeDeviceLinkClaim]
  /// does for a linked one. The restored history of the same account stays.
  /// The forced follow-up is stored first, so no restart opens the chats
  /// before it is done.
  Future<void> _finishRecoveredSession(
    PendingAccountRecovery pending,
    Session recovered,
  ) async {
    if (canonicalizeServerOrigin(recovered.baseUrl) != pending.origin ||
        recovered.accountId != pending.accountId ||
        recovered.deviceId != pending.deviceId ||
        recovered.token.isEmpty) {
      throw StateError('Recovery identity was substituted');
    }
    // The restore flag first: a stop between the two leaves a flag no
    // follow-up reads, never a follow-up without its flag.
    await _saveRecoveryFollowUpRestore(k1RestoreSupported, recovered);
    await _saveRecoveryFollowUp(
      k1RestoreSupported
          ? RecoveryFollowUpStep.restore
          : RecoveryFollowUpStep.recoveryKey,
      owner: recovered,
    );
    await localStore.saveSetting(
      _recoveredDeviceSetting,
      '${recovered.accountId}\u0000${recovered.deviceId}',
    );
    _recoveredDevice = true;
    await _recoveryCrypto.resumePendingEnrollment(
      accountId: pending.accountId,
      deviceId: pending.deviceId,
      state: pending.mlsState,
    );
    session = recovered;
    await _oweInitialKeyPackages(recovered);
    await _activateRecoveredIdentity(recovered, pending, saveSession: true);
    _recoveryPollTimer?.cancel();
    _recoveryPollTimer = null;
    pendingAccountRecovery = null;
    await localStore.deletePendingEnrollment(
      kind: PendingEnrollment.kindAccountRecovery,
      deviceId: pending.deviceId,
    );
    await _finishSignIn(() async {
      // L1: the version that replaces the lost devices with this one,
      // signed with the recovery key's list signer, before anything else.
      await _postRecoveryDeviceList(recovered);
      // Best effort: until the recovery version lands, the server refuses
      // this device's key packages (key_package_not_listed); they stay owed
      // and are retried with backoff, as after login.
      await _ensureKeyPackageSupply();
      await _refreshConversations(notify: true);
      await _refreshDevices();
    });
  }

  void _scheduleRecoveryPoll() {
    _recoveryPollTimer?.cancel();
    _recoveryPollTimer = null;
    final pending = pendingAccountRecovery;
    if (_disposed || pending == null || pending.needsLogin) return;
    var delay = pending.readyAt.difference(DateTime.now().toUtc());
    // A little after ready_at, so the server's clock has passed it too.
    delay += const Duration(seconds: 5);
    if (delay.isNegative || delay > _recoveryPollInterval) {
      delay = _recoveryPollInterval;
    }
    _recoveryPollTimer = Timer(delay, () {
      _recoveryPollTimer = null;
      unawaited(checkAccountRecovery());
    });
  }

  // ------------------------------------------------------ Load and hooks ---

  /// At start with no signed-in session: the waiting claim, if any, and a
  /// poll (design: poll at start, on resume and hourly).
  Future<void> _loadPendingAccountRecovery() async {
    if (!recoveryAvailable) return;
    PendingAccountRecovery? pending;
    try {
      pending = (await _storedAccountRecovery()).claim;
    } catch (_) {
      return;
    }
    pendingAccountRecovery = pending;
    if (pending != null && !pending.needsLogin) {
      unawaited(checkAccountRecovery());
    }
  }

  /// The stored K0 claim, if readable. An unreadable K0 row is deleted (it
  /// could never be resumed and would block every later recovery);
  /// [otherKind] reports an enrollment of another kind, which stays.
  Future<({PendingAccountRecovery? claim, bool otherKind})>
      _storedAccountRecovery() async {
    final stored = await localStore.loadPendingEnrollment();
    if (stored == null) return (claim: null, otherKind: false);
    if (stored.kind != PendingEnrollment.kindAccountRecovery) {
      return (claim: null, otherKind: true);
    }
    final claim = PendingAccountRecovery.fromEnrollment(stored);
    if (claim == null) {
      await localStore.deletePendingEnrollment(
        kind: PendingEnrollment.kindAccountRecovery,
        deviceId: stored.deviceId,
      );
    }
    return (claim: claim, otherKind: false);
  }

  /// A recovered session whose MLS state did not reach the store before the
  /// app stopped: the pending identity is opened again, so activation
  /// stores it.
  Future<void> _resumeRecoveredIdentity(Session restored) async {
    if (!recoveryAvailable) return;
    final PendingAccountRecovery? pending;
    try {
      pending = PendingAccountRecovery.fromEnrollment(
        await localStore.loadPendingEnrollment(),
      );
    } catch (_) {
      return;
    }
    if (pending == null) return;
    if (pending.accountId != restored.accountId ||
        pending.deviceId != restored.deviceId ||
        pending.origin != canonicalizeServerOrigin(restored.baseUrl)) {
      return;
    }
    // A row the promotion ledger names never loads (finding 4), so the
    // empty MLS state below is not the only thing that lets it resume.
    if (await localStore.loadCryptoState() == null) {
      await _recoveryCrypto.resumePendingEnrollment(
        accountId: pending.accountId,
        deviceId: pending.deviceId,
        state: pending.mlsState,
      );
      await _activateRecoveredIdentity(restored, pending, saveSession: false);
    }
    await localStore.deletePendingEnrollment(
      kind: PendingEnrollment.kindAccountRecovery,
      deviceId: pending.deviceId,
    );
  }

  /// Stores [recovered] with the pending identity [resumePendingEnrollment]
  /// opened as its MLS state. The native engine does it in one transaction
  /// with a promotion-ledger row (schema 18), so a later restore or identity
  /// change can never reactivate the frozen state (finding 4). A crypto
  /// service without that step (test fakes) takes the older steps.
  Future<void> _activateRecoveredIdentity(
    Session recovered,
    PendingAccountRecovery pending, {
    required bool saveSession,
  }) async {
    if (cryptoService case final EnrollmentPromotionCryptoService promoter) {
      await promoter.promotePendingEnrollment(
        recovered,
        kind: PendingEnrollment.kindAccountRecovery,
        promotionId: pending.requestId,
      );
      return;
    }
    if (saveSession) await localStore.saveSession(recovered);
    await _mlsCrypto?.activateSession(recovered);
    await localStore.saveSyncCursor(0);
  }

  /// Reads the follow-up step, the leak warning and the server's recovery
  /// status again.
  Future<void> refreshRecoveryNotices() => _loadSignedInRecoveryState();

  /// After any sign-in or restore: the follow-up, the leak warning and the
  /// server's recovery status.
  Future<void> _loadSignedInRecoveryState() async {
    final current = session;
    if (current == null) return;
    try {
      recoveryFollowUp = _decodeFollowUp(
          await localStore.loadSetting(_recoveryFollowUpSetting), current);
      _recoveryFollowUpWithRestore = recoveryFollowUp == null
          ? null
          : _decodeFollowUpRestore(
              await localStore.loadSetting(_recoveryFollowUpRestoreSetting),
              current);
      final day = _scopedLeakDay(
        await localStore.loadSetting(_passwordLeakSetting),
        current,
      );
      final dismissed = _scopedLeakDay(
        await localStore.loadSetting(_passwordLeakDismissedSetting),
        current,
      );
      _passwordLeakDay = _currentLeakDay(day, dismissed);
    } catch (_) {
      // Unreadable settings: nothing to show.
    }
    if (!identical(session, current)) return;
    await _loadRecoveredMark();
    if (!identical(session, current)) return;
    if (_recoveredDevice) {
      await _refreshGroupless(conversations.map((item) => item.id));
      if (!identical(session, current)) return;
    }
    notifyListeners();
    if (recoveryAvailable) await refreshRecoveryKeyStatus();
    if (!identical(session, current)) return;
    await _startK1Backups();
  }

  RecoveryFollowUpStep? _decodeFollowUp(String? raw, Session current) {
    if (raw == null || raw.isEmpty) return null;
    final parts = raw.split('\u0000');
    if (parts.length != 3 ||
        parts[0] != current.accountId ||
        parts[1] != current.deviceId) {
      return null;
    }
    for (final step in RecoveryFollowUpStep.values) {
      if (step.name == parts[2]) return step;
    }
    return null;
  }

  bool? _decodeFollowUpRestore(String? raw, Session current) {
    if (raw == null || raw.isEmpty) return null;
    final parts = raw.split('\u0000');
    if (parts.length != 3 ||
        parts[0] != current.accountId ||
        parts[1] != current.deviceId) {
      return null;
    }
    return switch (parts[2]) { '1' => true, '0' => false, _ => null };
  }

  Future<void> _saveRecoveryFollowUpRestore(
      bool withRestore, Session owner) async {
    final flag = withRestore ? '1' : '0';
    await localStore.saveSetting(_recoveryFollowUpRestoreSetting,
        '${owner.accountId}\u0000${owner.deviceId}\u0000$flag');
    _recoveryFollowUpWithRestore = withRestore;
  }

  Future<void> _saveRecoveryFollowUp(RecoveryFollowUpStep? step,
      {Session? owner}) async {
    final current = owner ?? session;
    if (step == null || current == null) {
      await localStore.saveSetting(_recoveryFollowUpSetting, '');
      await localStore.saveSetting(_recoveryFollowUpRestoreSetting, '');
      _recoveryFollowUpWithRestore = null;
    } else {
      await localStore.saveSetting(
        _recoveryFollowUpSetting,
        '${current.accountId}\u0000${current.deviceId}\u0000${step.name}',
      );
    }
    recoveryFollowUp = step;
    notifyListeners();
  }

  /// The leak settings belong to one account on one server: a later
  /// sign-in to another account on this device never shows (or hides) its
  /// warning.
  String _leakScope(Session owner) =>
      '${owner.baseUrl}\u0000${owner.accountId}\u0000';

  String? _scopedLeakDay(String? raw, Session owner) {
    final scope = _leakScope(owner);
    if (raw == null || !raw.startsWith(scope)) return null;
    return raw.substring(scope.length);
  }

  String? _currentLeakDay(String? day, String? dismissed) {
    if (day == null || day.isEmpty || day == dismissed) return null;
    final parsed = DateTime.tryParse('${day}T00:00:00Z');
    if (parsed == null) return null;
    final age = DateTime.now().toUtc().difference(parsed);
    return age > _passwordLeakNoticeWindow ? null : day;
  }

  /// `account.password_leak_suspected` (D79): local only, so a background
  /// pass may record it too.
  Future<void> _notePasswordLeak(SyncEvent event) async {
    final payload = event.payload;
    var day = payload is Map ? payload['day'] : null;
    if (day is! String || DateTime.tryParse('${day}T00:00:00Z') == null) {
      day = event.createdAt.toUtc().toIso8601String().substring(0, 10);
    }
    final owner = session;
    if (owner == null) return;
    try {
      final dismissed = _scopedLeakDay(
        await localStore.loadSetting(_passwordLeakDismissedSetting),
        owner,
      );
      final current = _currentLeakDay(day, dismissed);
      if (current == null || !identical(session, owner)) return;
      await localStore.saveSetting(
        _passwordLeakSetting,
        '${_leakScope(owner)}$current',
      );
      _passwordLeakDay = current;
    } catch (_) {
      return;
    }
    notifyListeners();
  }

  /// A password change ends the leak warning and the last follow-up step.
  Future<void> _afterPasswordChanged() async {
    final day = _passwordLeakDay;
    if (day != null) await dismissPasswordLeakWarning();
    if (recoveryFollowUp == RecoveryFollowUpStep.password) {
      await _saveRecoveryFollowUp(null);
    }
  }

  /// Account events from sync. Returns whether the status should be read
  /// again.
  bool _noteAccountSyncEvent(SyncEvent event) {
    final type = event.type;
    if (type == 'account.password_leak_suspected') {
      unawaited(_notePasswordLeak(event));
      return false;
    }
    if (type == joinRequestNoticeEventType) {
      // C1: a request waits for this owner or admin. Content-free.
      if (!joinRequestNotice) {
        joinRequestNotice = true;
        notifyListeners();
      }
      return false;
    }
    if (type == 'account.passkey_added' || type == 'account.passkey_removed') {
      // B7: a notice only; the K0 status is not read again for it.
      _notePasskeyEvent(event);
      return false;
    }
    return type.startsWith('account.recovery');
  }

  void _resumeAccountRecovery() {
    if (session != null) {
      final now = DateTime.now();
      final last = _recoveryStatusReadAt;
      if (recoveryAvailable &&
          (last == null || now.difference(last) > const Duration(minutes: 1))) {
        _recoveryStatusReadAt = now;
        unawaited(refreshRecoveryKeyStatus());
      }
      return;
    }
    if (pendingAccountRecovery != null && !pendingAccountRecovery!.needsLogin) {
      unawaited(checkAccountRecovery());
    }
  }

  // -------------------------------------------------- K0 step 8, no peer ---

  /// Whether [conversationId] is read-only because no one can add this
  /// device to it (design, client flow step 7; K0 step 8). It holds on a
  /// device a completed recovery enrolled, for a conversation it has no MLS
  /// group for, whose loaded member list names no other account: the
  /// recovery revoked every other device of this account, and a group
  /// changes only through a commit by a member device. The history stays
  /// readable; the composer is replaced by a notice. A Welcome makes it a
  /// normal conversation again.
  ///
  /// Until the member list has first loaded this reads false, so a
  /// conversation a peer is about to re-add this device to never shows the
  /// notice; the send guard ([_noPeerRefusal]) refuses in that window
  /// anyway. A member
  /// account whose devices are all gone still counts as a peer: the app
  /// cannot see other accounts' devices, and with no group nothing can be
  /// encrypted there either.
  bool readOnlyWithoutPeer(String conversationId) {
    if (!_recoveredDevice ||
        !_grouplessConversations.contains(conversationId)) {
      return false;
    }
    // While a membership event has dropped the list, the last loaded one
    // decides, so the notice does not blink.
    if (!membersByConversation.containsKey(conversationId)) {
      return _lastKnownNoPeer.contains(conversationId);
    }
    return !_hasOtherMemberAccount(conversationId);
  }

  bool _hasOtherMemberAccount(String conversationId) {
    final self = session?.accountId;
    return membersFor(conversationId).any((member) => member.accountId != self);
  }

  /// Keeps what a freshly loaded member list says about other accounts.
  void _noteRosterPeers(String conversationId) {
    if (_hasOtherMemberAccount(conversationId)) {
      _lastKnownNoPeer.remove(conversationId);
    } else {
      _lastKnownNoPeer.add(conversationId);
    }
    _profileRosterChanged();
  }

  /// Reads the recovered-device mark for this session, once. An unreadable
  /// mark counts as set (closed): only group-less conversations are
  /// affected, and nothing could be encrypted there anyway.
  Future<void> _loadRecoveredMark() {
    final current = session;
    final generation = _sessionGeneration;
    if (current == null || _recoveredMarkGeneration == generation) {
      return Future<void>.value();
    }
    final running = _recoveredMarkLoad;
    if (running != null) return running;
    final load = () async {
      bool recovered;
      try {
        recovered = await localStore.loadSetting(_recoveredDeviceSetting) ==
            '${current.accountId}\u0000${current.deviceId}';
      } catch (_) {
        recovered = true;
      }
      if (generation == _sessionGeneration && identical(session, current)) {
        _recoveredDevice = recovered;
        _recoveredMarkGeneration = generation;
      }
    }();
    _recoveredMarkLoad = load;
    return load.whenComplete(() {
      if (identical(_recoveredMarkLoad, load)) _recoveredMarkLoad = null;
    });
  }

  /// Whether this device was in the encrypted group of [conversationId], is
  /// not in it now, and so waits for another member's device to add it:
  /// the user left on this device or the group removed it, and the account
  /// was added again. Nothing can be read or sent here until then. A
  /// conversation nobody has set up yet does not count.
  bool waitingToBeAddedAgain(String conversationId) =>
      _waitingForReadd.contains(conversationId);

  /// Reads [waitingToBeAddedAgain] for [changed], or for every conversation
  /// newly in the list. Kept in memory: it follows from the group and the
  /// processed markers, so a restart finds it again.
  Future<void> _refreshWaitingForReadd([String? changed]) async {
    final mls = _mlsCrypto;
    final owner = session;
    final generation = _sessionGeneration;
    if (mls == null || owner == null) return;
    var redraw = false;
    if (changed == null) {
      final listed = {for (final item in conversations) item.id};
      _readdChecked.retainAll(listed);
      final before = _waitingForReadd.length;
      _waitingForReadd.retainAll(listed);
      _heldForReadd.retainAll(listed);
      redraw = _waitingForReadd.length != before;
    }
    final ids = changed != null
        ? <String>[changed]
        : [
            for (final item in conversations)
              if (!_readdChecked.contains(item.id)) item.id,
          ];
    for (final id in ids) {
      final bool waiting;
      try {
        waiting = await mls.groupEpoch(id) == null &&
            await localStore.lastAppliedMlsEvent(id) > 0;
      } catch (_) {
        continue; // Read again with the next list.
      }
      if (_disposed || !_refreshOwned(owner, generation)) return;
      _readdChecked.add(id);
      if (!waiting) _heldForReadd.remove(id);
      redraw |=
          waiting ? _waitingForReadd.add(id) : _waitingForReadd.remove(id);
    }
    if (redraw) {
      // A send held for it looks again.
      _removalHoldsSettled();
      notifyListeners();
    }
  }

  /// The send guard, read again now and closed when unsure: why nothing
  /// may be sent to [conversationId], or null. Until the recovered-device
  /// mark is read, sends wait for it; a member list not loaded refuses
  /// with a neutral reason unless the last loaded one had no other account.
  Future<String?> _noPeerRefusal(String conversationId) async {
    if (_recoveredMarkGeneration != _sessionGeneration) {
      await _loadRecoveredMark();
      if (_recoveredMarkGeneration != _sessionGeneration) {
        return l10n.chatNoPeerCheckFailed;
      }
    }
    if (!_recoveredDevice) return null;
    final mls = _mlsCrypto;
    if (mls == null) return null;
    bool groupless;
    try {
      groupless = await mls.groupEpoch(conversationId) == null;
    } catch (_) {
      groupless = true;
    }
    _grouplessChecked.add(conversationId);
    if (!groupless) {
      if (_grouplessConversations.remove(conversationId)) notifyListeners();
      return null;
    }
    if (_grouplessConversations.add(conversationId)) notifyListeners();
    if (!membersByConversation.containsKey(conversationId)) {
      return _lastKnownNoPeer.contains(conversationId)
          ? l10n.chatNoPeerReadOnly
          : l10n.chatNoPeerCheckFailed;
    }
    return _hasOtherMemberAccount(conversationId)
        ? null
        : l10n.chatNoPeerReadOnly;
  }

  /// Reads which of [conversationIds] this recovered device holds no group
  /// for, and redraws when that changed. Only conversations not read before
  /// are read, unless [force]: a Welcome clears the mark by itself.
  Future<void> _refreshGroupless(
    Iterable<String> conversationIds, {
    bool force = false,
  }) async {
    final mls = _mlsCrypto;
    final owner = session;
    final generation = _sessionGeneration;
    if (!_recoveredDevice || mls == null || owner == null) return;
    var changed = false;
    for (final id in conversationIds.toList(growable: false)) {
      if (!force && _grouplessChecked.contains(id)) continue;
      bool groupless;
      try {
        groupless = await mls.groupEpoch(id) == null;
      } catch (_) {
        groupless = true;
      }
      if (_disposed || !_refreshOwned(owner, generation)) return;
      _grouplessChecked.add(id);
      changed |= groupless
          ? _grouplessConversations.add(id)
          : _grouplessConversations.remove(id);
    }
    if (changed) notifyListeners();
  }
}
