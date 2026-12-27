import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:private_messenger/crypto/app_payload.dart';
import 'package:private_messenger/crypto/mls_commit_bundle.dart';
import 'package:private_messenger/crypto/native_crypto_bindings.dart';

/// SDK M1 (docs/sdk.md, D139): the shared vectors in `sdk/vectors/`, which
/// the Rust SDK writes and checks in `sdk/core/tests/vectors.rs`. Both
/// clients must write and read the same bytes.
void main() {
  Map<String, Object?> load(String name) => jsonDecode(
        File('../sdk/vectors/$name').readAsStringSync(),
      ) as Map<String, Object?>;
  Uint8List unhex(String text) => Uint8List.fromList([
        for (var i = 0; i < text.length; i += 2)
          int.parse(text.substring(i, i + 2), radix: 16),
      ]);

  test('the app pads a payload by the shared rule (D146)', () {
    final vector = jsonDecode(
      File('../testing/vectors/vap-padding-v1.json').readAsStringSync(),
    ) as Map<String, Object?>;
    for (final raw in vector['cases'] as List<Object?>) {
      final item = raw as Map<String, Object?>;
      final inner = item['inner_bytes'] as int;
      expect(
        AppPayloadCodec.vapPaddedLength(inner),
        item['framed_bytes'],
        reason: '$inner',
      );
      expect(
        AppPayloadCodec.framedLength(inner),
        lessThanOrEqualTo(item['framed_bytes'] as int),
      );
    }
    final tooLarge = vector['too_large_inner_bytes'] as int;
    expect(
      () => AppPayloadCodec.vapPaddedLength(tooLarge),
      throwsFormatException,
    );
    expect(
      {for (var n = 1; n < tooLarge; n++) AppPayloadCodec.vapPaddedLength(n)},
      hasLength(vector['distinct_lengths'] as int),
    );
  });

  test('a payload padded by the older rule still reads', () {
    final codec = AppPayloadCodec();
    final padded = codec.encode(
      type: AppPayloadType.text,
      conversationId: 'conv-1',
      senderDeviceId: 'dev-a',
      actionId: 'act-1',
      body: const {'text': 'hello'},
    );
    expect(padded, hasLength(1024));
    final outcome = codec.classify(
      padded.sublist(0, 256),
      conversationId: 'conv-1',
      senderDeviceId: 'dev-a',
      actionId: 'act-1',
    );
    expect((outcome as DecodedAppPayload).payload.body['text'], 'hello');
  });

  group('VAP1', () {
    final vector = load('vap1-v1.json');
    final context = vector['context'] as Map<String, Object?>;
    final codec = AppPayloadCodec();

    for (final raw in vector['encode'] as List<Object?>) {
      final item = raw as Map<String, Object?>;
      test('encode ${item['name']}', () {
        final type = AppPayloadType.values.singleWhere(
          (candidate) => candidate.wireName == item['type'],
        );
        final text = item['text'] as String;
        final target = item['target'] as String;
        final body = switch (type) {
          AppPayloadType.text => <String, Object?>{'text': text},
          AppPayloadType.reply => <String, Object?>{
              'text': text,
              'reply_to_id': target,
            },
          AppPayloadType.edit => <String, Object?>{
              'message_id': target,
              'text': text,
            },
          AppPayloadType.delete => <String, Object?>{'message_id': target},
          AppPayloadType.reaction => <String, Object?>{
              'message_id': target,
              'reaction': item['reaction'],
            },
          _ => throw StateError('not a text-family type'),
        };
        final padded = codec.encode(
          type: type,
          conversationId: context['conversation_id'] as String,
          senderDeviceId: context['sender_device_id'] as String,
          actionId: context['action_id'] as String,
          body: body,
        );
        final length = ByteData.sublistView(padded).getUint32(4, Endian.big);
        expect(padded.sublist(0, 4), ascii.encode('VAP1'));
        expect(
          utf8.decode(padded.sublist(8, 8 + length)),
          item['inner_json'],
        );
        expect(padded.length, item['framed_length']);
      });
    }

    for (final raw in vector['classify'] as List<Object?>) {
      final item = raw as Map<String, Object?>;
      test('classify ${item['name']}', () {
        final ctx = item['context'] as Map<String, Object?>;
        final expected = item['expected'] as Map<String, Object?>;
        final outcome = codec.classify(
          unhex(item['padded_hex'] as String),
          conversationId: ctx['conversation_id'] as String,
          senderDeviceId: ctx['sender_device_id'] as String,
          actionId: ctx['action_id'] as String,
        );
        switch (expected['outcome']) {
          case 'decoded':
            final payload = (outcome as DecodedAppPayload).payload;
            expect(payload.type.wireName, expected['type']);
            expect(payload.body['text'], expected['text']);
            expect(payload.expiresAtMs, expected['expires_at_ms']);
          case 'unsupported':
            expect(
              (outcome as UnsupportedAppPayload).hidden,
              expected['hidden'],
            );
          case 'invalid':
            expect(outcome, isA<InvalidAppPayload>());
          default:
            fail('unknown outcome ${expected['outcome']}');
        }
      });
    }
  });

  group('commit bundle', () {
    final vector = load('commit-bundle-v1.json');
    for (final raw in vector['bundles'] as List<Object?>) {
      final item = raw as Map<String, Object?>;
      test('${item['name']} round-trips byte for byte', () {
        final encoded = utf8.encode(item['encoded'] as String);
        final bundle = MlsCommitBundle.decode(encoded);
        expect(bundle.encode(), encoded);
        expect(bundle.isUpdateOnly, item['update_only']);
        // The request is parsed by the server, so its key order is free.
        expect(
          jsonDecode(jsonEncode(bundle.toRequestJson('idem-1'))),
          item['request_json'],
        );
      });
    }
    test('refuses what the Rust decoder refuses', () {
      for (final reject
          in (vector['rejects'] as List<Object?>).cast<String>()) {
        expect(
          () => MlsCommitBundle.decode(utf8.encode(reject)),
          throwsA(anything),
          reason: reject,
        );
      }
    });
  });

  group('membership changes', () {
    final vector = load('membership-changes-v2.json');
    test('the self-update list', () {
      expect(emptyMembershipChanges, unhex(vector['empty_hex'] as String));
    });
    for (final raw in vector['cases'] as List<Object?>) {
      final item = raw as Map<String, Object?>;
      test('${item['name']} encodes byte for byte', () {
        final adds = [
          for (final a in item['adds'] as List<Object?>)
            a as Map<String, Object?>,
        ];
        final removes = [
          for (final r in item['removes'] as List<Object?>)
            r as Map<String, Object?>,
        ];
        final List<int> encoded;
        if (item['version'] == 1) {
          encoded = encodeMembershipChanges(
            adds: [
              for (final a in adds)
                (
                  keyPackage: unhex(a['key_package_hex'] as String),
                  accountId: a['account_id'] as String,
                  deviceId: a['device_id'] as String,
                ),
            ],
            removes: [
              for (final r in removes)
                (
                  accountId: r['account_id'] as String,
                  deviceId: r['device_id'] as String,
                ),
            ],
          );
        } else {
          encoded = encodeKeyedMembershipChanges(
            adds: [
              for (final a in adds)
                (
                  keyPackage: unhex(a['key_package_hex'] as String),
                  accountId: utf8.encode(a['account_id'] as String),
                  deviceId: utf8.encode(a['device_id'] as String),
                  signingKey: unhex(a['signing_key_hex'] as String),
                ),
            ],
            removes: [
              for (final r in removes)
                (
                  accountId: utf8.encode(r['account_id'] as String),
                  deviceId: utf8.encode(r['device_id'] as String),
                ),
            ],
          );
        }
        expect(encoded, unhex(item['encoded_hex'] as String));
      });
    }
  });
}
