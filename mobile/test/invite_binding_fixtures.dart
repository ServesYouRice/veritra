import 'dart:typed_data';

import 'package:private_messenger/core/membership_invite_link.dart';
import 'package:private_messenger/core/membership_models.dart';
import 'package:private_messenger/crypto/mls_limits.dart';

import 'test_crypto_service.dart';

/// The inviting device's key in the default fixtures (40 41 .., an ML-DSA-87
/// key's size).
final Uint8List defaultInviterKey = Uint8List.fromList(
  List<int>.generate(deviceSigningKeyBytes, (i) => (0x40 + i) & 0xff),
);

/// A new link whose key commitment names [signingKey] (default
/// [defaultInviterKey]).
MembershipInviteLink newInviteLink({
  String origin = 'https://localhost:8080',
  List<int>? signingKey,
}) =>
    MembershipInviteLink.generate(
      origin: origin,
      inviterSigningKey: signingKey ?? defaultInviterKey,
    );

/// What an honest creating device binds [link] to (D90, v3): the tag and the
/// signature (the test engine's stand-in, see [fakeInviteSignature]) over the
/// fields. Defaults name a group `conv_1` and the inviter `acct_alice` on
/// `dev_alice`; [anchorGroupId] defaults to the target for a group and to
/// `conv_shared_1` for a community.
InviteBinding honestBinding(
  MembershipInviteLink link, {
  InviteTargetKind kind = InviteTargetKind.group,
  String targetId = 'conv_1',
  String? anchorGroupId,
  String accountId = 'acct_alice',
  String deviceId = 'dev_alice',
  List<int>? signingKey,
}) {
  final key = Uint8List.fromList(signingKey ?? defaultInviterKey);
  final anchor = anchorGroupId ??
      (kind == InviteTargetKind.group ? targetId : 'conv_shared_1');
  return InviteBinding(
    kind: kind,
    targetId: targetId,
    anchorGroupId: anchor,
    inviterAccountId: accountId,
    inviterDeviceId: deviceId,
    inviterSigningKey: key,
    tag: link.bindingTag(
      kind: kind,
      targetId: targetId,
      anchorGroupId: anchor,
      inviterAccountId: accountId,
      inviterDeviceId: deviceId,
      inviterSigningKey: key,
    ),
    signature: fakeInviteSignature(
      key,
      link.bindingMessage(
        kind: kind,
        targetId: targetId,
        anchorGroupId: anchor,
        inviterAccountId: accountId,
        inviterDeviceId: deviceId,
        inviterSigningKey: key,
      ),
    ),
  );
}

/// [binding] with one field changed, tag untouched.
InviteBinding tampered(
  InviteBinding binding, {
  InviteTargetKind? kind,
  String? targetId,
  String? anchorGroupId,
  String? accountId,
  String? deviceId,
  List<int>? signingKey,
  String? tag,
  List<int>? signature,
}) =>
    InviteBinding(
      kind: kind ?? binding.kind,
      targetId: targetId ?? binding.targetId,
      anchorGroupId: anchorGroupId ?? binding.anchorGroupId,
      inviterAccountId: accountId ?? binding.inviterAccountId,
      inviterDeviceId: deviceId ?? binding.inviterDeviceId,
      inviterSigningKey: Uint8List.fromList(
        signingKey ?? binding.inviterSigningKey,
      ),
      tag: tag ?? binding.tag,
      signature: Uint8List.fromList(signature ?? binding.signature),
    );
