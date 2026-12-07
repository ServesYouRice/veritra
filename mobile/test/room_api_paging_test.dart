// D146: the server stops a page of room commits at 4 MiB and says `more`;
// ApiClientRoomApi follows it, a bounded number of pages.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:private_messenger/calls/room/room_api.dart';
import 'package:private_messenger/core/api_client.dart';

class _PagingClient extends ApiClient {
  _PagingClient(this.pages) : super(baseUrl: 'https://veritra.test');

  /// Pages by `after`: the commits' epochs and whether more follow.
  final Map<int, (List<int>, bool)> pages;
  final List<int> asked = [];

  @override
  Future<Map<String, Object?>> roomCommits(
    String token,
    String callId, {
    required int after,
  }) async {
    asked.add(after);
    final (epochs, more) = pages[after] ?? (const <int>[], false);
    return <String, Object?>{
      'commits': [
        for (final epoch in epochs)
          <String, Object?>{
            'epoch': epoch,
            'committer_device_id': 'dev_a',
            'commit': base64Encode([epoch]),
          },
      ],
      'more': more,
    };
  }
}

void main() {
  test('follows more until the server stops saying it', () async {
    final client = _PagingClient({
      0: ([1], true),
      1: ([2, 3], true),
      3: ([4], false),
    });
    final records = await ApiClientRoomApi(client, () => 't').commits(
      'call',
      after: 0,
    );
    expect(records.map((r) => r.epoch), [1, 2, 3, 4]);
    expect(client.asked, [0, 1, 3]);
  });

  test('a page without more is the last', () async {
    final client = _PagingClient({
      0: ([1, 2], false)
    });
    final records = await ApiClientRoomApi(client, () => 't').commits(
      'call',
      after: 0,
    );
    expect(records.map((r) => r.epoch), [1, 2]);
    expect(client.asked, [0]);
  });

  test('stops after a bounded number of pages', () async {
    final client = _PagingClient({
      for (var i = 0; i < 20; i++) i: ([i + 1], true),
    });
    final records = await ApiClientRoomApi(client, () => 't').commits(
      'call',
      after: 0,
    );
    expect(records.length, 8);
    expect(client.asked.length, 8);
  });
}
