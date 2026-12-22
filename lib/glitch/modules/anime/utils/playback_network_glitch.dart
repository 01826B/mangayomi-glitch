import 'dart:io';

import 'package:mangayomi/glitch/eval/mihon/runtime_glitch.dart';
import 'package:mangayomi/models/source.dart';
import 'package:mangayomi/repositories/source_repository.dart';
import 'package:mangayomi/services/http/hls_proxy.dart';

File? mihonPlaybackRootsGlitch(int? sourceId, {required bool isLocal}) {
  if (isLocal ||
      sourceId == null ||
      sourceRepository.getById(sourceId)?.sourceCodeLanguage !=
          SourceCodeLanguage.mihon) {
    return null;
  }
  final pem = mihonRootCertificatesGlitch();
  final dir = Directory.systemTemp.createTempSync('mihon-roots-');
  return File.fromUri(dir.uri.resolve('roots.pem'))..writeAsStringSync(pem);
}

Map<String, String> playbackNetworkOptionsGlitch(File? roots) => {
  'network-timeout': '35',
  'tls-verify': roots == null ? 'no' : 'yes',
  if (roots != null) 'tls-ca-file': roots.path,
};

void stopPlaybackPrefetchGlitch() =>
    HlsProxyService.instance.stopPrefetchGlitch();

Future<String> playbackUrlGlitch(
  String url,
  Map<String, String>? headers, {
  required bool isLocal,
  Duration start = Duration.zero,
  bool mihon = false,
}) async {
  final uri = Uri.tryParse(url);
  if (mihon && !isLocal) {
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty) {
      throw const FormatException('Mihon playback requires HTTPS');
    }
    return url;
  }
  if (!isLocal && uri != null) {
    HlsProxyService.instance.setPlaybackStartGlitch(uri, start);
  }
  if (isLocal ||
      uri == null ||
      !['http', 'https'].contains(uri.scheme) ||
      ['localhost', '127.0.0.1', '::1'].contains(uri.host) ||
      !RegExp(r'\.m3u8?$', caseSensitive: false).hasMatch(uri.path)) {
    return url;
  }
  return HlsProxyService.instance.createUrl(url, headers ?? {}, start: start);
}
