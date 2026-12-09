import 'dart:convert';
import 'dart:isolate';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:mangayomi/services/sync/sync_transport.dart';

const int glitchSyncIsolateThresholdBytes = 32 * 1024;

Future<Map<String, dynamic>> glitchPostSync(
  http.Client client,
  String server,
  String accessToken,
  Map<String, dynamic> body,
) async {
  final encoded = await glitchEncodeJson(body);
  final response = await client.post(
    Uri.parse('$server/api/sync/v1'),
    headers: {'Content-Type': 'application/json', 'Cookie': 'id=$accessToken'},
    body: encoded,
  );
  if (response.statusCode != 200) {
    throw SyncRefused.fromBody(response.statusCode, response.bodyBytes);
  }
  return glitchDecodeJson(response.bodyBytes);
}

@visibleForTesting
Future<Uint8List> glitchEncodeJson(Map<String, dynamic> body) async {
  if (_rowCount(body) < 200) {
    return Uint8List.fromList(utf8.encode(jsonEncode(body)));
  }
  return Isolate.run(() => Uint8List.fromList(utf8.encode(jsonEncode(body))));
}

@visibleForTesting
Future<Map<String, dynamic>> glitchDecodeJson(Uint8List bytes) async {
  if (bytes.length < glitchSyncIsolateThresholdBytes) {
    return jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
  }
  return Isolate.run(
    () => jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>,
  );
}

int _rowCount(Map<String, dynamic> body) {
  var n = 0;
  for (final value in body.values) {
    if (value is List) n += value.length;
  }
  return n;
}
