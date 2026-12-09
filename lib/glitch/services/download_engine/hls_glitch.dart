import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:encrypt/encrypt.dart' as encrypt;
import 'package:mangayomi/glitch/services/http/hls_key_glitch.dart';
import 'package:mangayomi/services/download_manager/m3u8/m3u8_downloader.dart';
import 'package:path/path.dart' as p;

import 'fetch_glitch.dart';

import 'package:mangayomi/glitch/models/download_job_glitch.dart';

typedef HlsSegmentGlitch = ({
  String url,
  String? keyUrl,
  Uint8List? iv,
  int sequence,
});

class HlsPlaylistGlitch {
  const HlsPlaylistGlitch(this.url, this.segments);
  final String url;
  final List<HlsSegmentGlitch> segments;
}

HlsPlaylistGlitch parseHlsGlitch(String url, String body) {
  final segments = <HlsSegmentGlitch>[];
  String? keyUrl;
  Uint8List? iv;
  var encrypted = false;
  var sequence = 0;
  for (final raw in const LineSplitter().convert(body)) {
    final line = raw.trim();
    if (line.isEmpty) continue;
    if (line.startsWith('#EXT-X-MEDIA-SEQUENCE:')) {
      sequence = int.tryParse(line.substring(22).trim()) ?? 0;
    } else if (line.startsWith('#EXT-X-BYTERANGE')) {
      throw const DownloadFatalGlitch(
        'Byte-range HLS playlists are unsupported',
      );
    } else if (line.startsWith('#EXT-X-KEY:')) {
      final attributes = _attributes(line.substring(11));
      final method = attributes['METHOD']?.toUpperCase();
      if (method == null || method == 'NONE') {
        encrypted = false;
        keyUrl = null;
        iv = null;
      } else if (method == 'AES-128') {
        encrypted = true;
        final reference = attributes['URI'];
        keyUrl = reference == null
            ? null
            : resolveM3u8Reference(url, reference);
        iv = _hex(attributes['IV']);
      } else {
        throw DownloadFatalGlitch('Unsupported HLS encryption $method');
      }
    } else if (line.startsWith('#EXT-X-MAP:')) {
      final reference = _attributes(line.substring(11))['URI'];
      if (reference != null) {
        segments.add((
          url: resolveM3u8Reference(url, reference),
          keyUrl: null,
          iv: null,
          sequence: -1,
        ));
      }
    } else if (!line.startsWith('#')) {
      segments.add((
        url: resolveM3u8Reference(url, line),
        keyUrl: encrypted ? keyUrl ?? '' : null,
        iv: iv,
        sequence: sequence++,
      ));
    }
  }
  return HlsPlaylistGlitch(url, segments);
}

Map<String, String> _attributes(String text) => {
  for (final match in RegExp(r'([A-Z0-9-]+)=("[^"]*"|[^,]*)').allMatches(text))
    match[1]!: match[2]!.startsWith('"')
        ? match[2]!.substring(1, match[2]!.length - 1)
        : match[2]!,
};

Uint8List? _hex(String? value) {
  if (value == null) return null;
  final digits = value.toLowerCase().replaceFirst('0x', '').padLeft(32, '0');
  return Uint8List.fromList([
    for (var i = 0; i < 32; i += 2)
      int.parse(digits.substring(i, i + 2), radix: 16),
  ]);
}

Future<HlsPlaylistGlitch> loadHlsGlitch(
  DownloadFetchGlitch fetch,
  String url,
  Map<String, String>? headers,
) async {
  var current = url;
  for (var depth = 0; depth < 5; depth++) {
    final body = utf8.decode(
      await fetch.bytes(current, headers),
      allowMalformed: true,
    );
    final variant = selectM3u8VariantUrl(current, body);
    if (variant == null) return parseHlsGlitch(current, body);
    current = variant;
  }
  throw const DownloadFatalGlitch('Too many nested HLS playlists');
}

Future<void> transferHlsGlitch({
  required DownloadFetchGlitch fetch,
  required String url,
  required Map<String, String>? headers,
  required File output,
  required Directory temp,
  required void Function(double fraction) onProgress,
  int workers = 4,
}) async {
  final overrides = HlsKeyGlitch(headers ?? const {});
  final plain = headers == null ? null : overrides.headers;
  var playlist = await loadHlsGlitch(fetch, url, plain);
  final total = playlist.segments.length;
  if (total == 0) {
    throw const DownloadRetryGlitch(
      'The playlist has no segments',
      refresh: true,
    );
  }
  await temp.create(recursive: true);
  final keys = <String, Future<Uint8List>>{};
  Future<HlsPlaylistGlitch>? reload;
  var done = 0;
  File segmentFile(int index) => File(p.join(temp.path, 'TS_${index + 1}.ts'));
  final queue = Queue<int>();
  for (var index = 0; index < total; index++) {
    final file = segmentFile(index);
    if (file.existsSync() && file.lengthSync() > 0) {
      done++;
    } else {
      queue.add(index);
    }
  }
  onProgress(done / (total + 1));

  Future<void> one(int index, HlsSegmentGlitch segment) async {
    final file = segmentFile(index);
    final raw = File('${file.path}.raw');
    await fetch.file(segment.url, plain, raw);
    if (hlsMarkupGlitch(raw)) {
      raw.deleteSync();
      throw const DownloadRetryGlitch('A segment is a web page', refresh: true);
    }
    final keyUrl = segment.keyUrl;
    if (keyUrl == null) {
      await raw.rename(file.path);
      return;
    }
    final key =
        overrides.of(keyUrl) ??
        await keys.putIfAbsent(keyUrl, () => fetch.bytes(keyUrl, plain));
    if (key.length != 16) {
      throw const DownloadRetryGlitch('Invalid HLS key', refresh: true);
    }
    final iv = segment.iv ?? _sequenceIv(segment.sequence);
    final staged = '${file.path}.part';
    await _decryptApart(raw.path, staged, key, iv);
    await File(staged).rename(file.path);
    await raw.delete();
  }

  Future<void> worker() async {
    while (queue.isNotEmpty) {
      final index = queue.removeFirst();
      try {
        await one(index, playlist.segments[index]);
      } on DownloadRetryGlitch catch (error) {
        if (!error.refresh) rethrow;
        final fresh = await (reload ??= loadHlsGlitch(fetch, url, plain));
        if (fresh.segments.length != total ||
            fresh.segments[index].url == playlist.segments[index].url) {
          rethrow;
        }
        playlist = fresh;
        keys.clear();
        await one(index, fresh.segments[index]);
      }
      done++;
      onProgress(done / (total + 1));
    }
  }

  final failures = <Object>[];
  await Future.wait([
    for (var i = 0; i < workers.clamp(1, 8); i++)
      worker().catchError((Object error) {
        failures.add(error);
        queue.clear();
      }),
  ]);
  if (failures.isNotEmpty) throw failures.first;
  await _mergeApart(output.path, temp.path, total);
  await temp.delete(recursive: true);
  onProgress(1);
}

Future<void> _decryptApart(
  String source,
  String target,
  Uint8List key,
  Uint8List iv,
) => Isolate.run(() => _decrypt(source, target, key, iv));

Future<void> _mergeApart(String output, String directory, int total) =>
    Isolate.run(() => mergeM3u8Segments(output, directory, total));

File hlsSegmentFileGlitch(Directory temp, int index) =>
    File(p.join(temp.path, 'TS_${index + 1}.ts'));

Uint8List hlsSegmentIvGlitch(HlsSegmentGlitch segment) =>
    segment.iv ?? _sequenceIv(segment.sequence);

Future<void> assembleHlsGlitch({
  required Directory temp,
  required File output,
  required List<({Uint8List? key, Uint8List? iv})> segments,
  void Function(double fraction)? onProgress,
}) async {
  for (var index = 0; index < segments.length; index++) {
    final file = hlsSegmentFileGlitch(temp, index);
    if (!file.existsSync() || file.lengthSync() == 0) {
      final raw = File('${file.path}.raw');
      if (!raw.existsSync() || raw.lengthSync() == 0) {
        throw DownloadRetryGlitch('Segment ${index + 1} is missing');
      }
      final segment = segments[index];
      if (segment.key == null) {
        await raw.rename(file.path);
      } else {
        final staged = '${file.path}.part';
        await _decryptApart(raw.path, staged, segment.key!, segment.iv!);
        await File(staged).rename(file.path);
        await raw.delete();
      }
    }
    onProgress?.call((index + 1) / (segments.length + 1));
  }
  await _mergeApart(output.path, temp.path, segments.length);
  await temp.delete(recursive: true);
  onProgress?.call(1);
}

bool hlsMarkupGlitch(File file) {
  final reader = file.openSync();
  final Uint8List head;
  try {
    head = reader.readSync(64);
  } finally {
    reader.closeSync();
  }
  final text = utf8
      .decode(head, allowMalformed: true)
      .replaceFirst('\u{feff}', '')
      .trimLeft()
      .toLowerCase();
  return text.startsWith('<!doctype') ||
      text.startsWith('<html') ||
      text.startsWith('<head') ||
      text.startsWith('<body');
}

Uint8List _sequenceIv(int sequence) {
  final iv = Uint8List(16);
  ByteData.view(iv.buffer).setUint64(8, sequence);
  return iv;
}

void _decrypt(String source, String target, Uint8List key, Uint8List iv) {
  final cipher = encrypt.AES(encrypt.Key(key), mode: encrypt.AESMode.cbc);
  final plain = cipher.decrypt(
    encrypt.Encrypted(File(source).readAsBytesSync()),
    iv: encrypt.IV(iv),
  );
  File(target).writeAsBytesSync(plain, flush: true);
}
