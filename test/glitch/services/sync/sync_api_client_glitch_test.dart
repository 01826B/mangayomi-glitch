import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mangayomi/services/sync/sync_api_client.dart';
import 'package:mangayomi/services/sync/sync_transport.dart';
import 'package:mangayomi/glitch/services/sync/sync_api_client_glitch.dart';

void main() {
  Map<String, dynamic> bigBody(int rows) => {
    'since': 1,
    'chapters': [
      for (var i = 0; i < rows; i++)
        {'clientId': i, 'name': 'Chapter $i', 'url': '/c/$i', 'isRead': false},
    ],
  };

  test('small payload round-trips inline', () async {
    late http.Request seen;
    final client = MockClient((request) async {
      seen = request;
      return http.Response(jsonEncode({'ok': true, 'hasMore': false}), 200);
    });

    final result = await glitchPostSync(client, 'https://s.example', 'tok', {
      'since': 1,
      'manga': [],
    });

    expect(seen.url.toString(), 'https://s.example/api/sync/v1');
    expect(seen.headers['Content-Type'], startsWith('application/json'));
    expect(seen.headers['Cookie'], 'id=tok');
    expect(jsonDecode(seen.body), {'since': 1, 'manga': []});
    expect(result, {'ok': true, 'hasMore': false});
  });

  test('large payload round-trips through the isolate path', () async {
    final body = bigBody(5000);
    final encoded = await glitchEncodeJson(body);
    expect(encoded.length, greaterThan(glitchSyncIsolateThresholdBytes));
    expect(jsonDecode(utf8.decode(encoded)), body);

    final responseBody = jsonEncode(bigBody(3000)..['hasMore'] = true);
    final client = MockClient((request) async {
      expect(jsonDecode(request.body), body);
      return http.Response(responseBody, 200);
    });
    final result = await glitchPostSync(client, 'https://s', 't', body);
    expect(result, jsonDecode(responseBody));
  });

  test('non-200 responses are refused with the status', () async {
    final client = MockClient((_) async => http.Response('nope', 401));
    await expectLater(
      glitchPostSync(client, 'https://s', 't', {'since': 0}),
      throwsA(isA<SyncRefused>()),
    );
  });

  test('upstream SyncApiClient.postSync routes through the override', () async {
    var hits = 0;
    final client = MockClient((request) async {
      hits++;
      return http.Response(jsonEncode({'syncedAt': 9}), 200);
    });
    final result = await SyncApiClient(client)
        .postSync('https://s', 't', {'since': 0});
    expect(hits, 1);
    expect(result, {'syncedAt': 9});
  });
}
