import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:mangayomi/models/page.dart';
import 'package:mangayomi/utils/avif.dart';
import 'package:mangayomi/utils/downloaded_page_file.dart';

bool validDownloadImage(Uint8List bytes) =>
    isJpegImage(bytes) ||
    isPngImage(bytes) ||
    isWebpImage(bytes) ||
    isGifImage(bytes) ||
    isAvifImage(bytes);

Future<void> writeDownloadReceipt(
  PageUrl page,
  File file, {
  String? extension,
}) async {
  final receipt = File('${page.fileName}.complete-glitch');
  final staged = File('${receipt.path}.part');
  await staged.writeAsString(
    jsonEncode({
      'url': page.url,
      'size': await file.length(),
      'extension': ?extension,
    }),
    flush: true,
  );
  await staged.rename(receipt.path);
}

bool verifiedDownloadFile(PageUrl page, File file) {
  try {
    final receipt = jsonDecode(
      File('${page.fileName}.complete-glitch').readAsStringSync(),
    ) as Map;
    return receipt['url'] == page.url &&
        receipt['size'] is int &&
        receipt['size'] > 0 &&
        file.lengthSync() == receipt['size'];
  } catch (_) {
    return false;
  }
}

class DownloadUrlExpired implements Exception {
  const DownloadUrlExpired(this.status);
  final int status;
  @override
  String toString() => 'Download URL rejected (HTTP $status)';
}
