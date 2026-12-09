import 'dart:convert';
import 'dart:io';

import 'package:archive/archive_io.dart';
import 'package:isar_community/isar.dart';
import 'package:mangayomi/models/category.dart';
import 'package:mangayomi/models/chapter.dart';
import 'package:mangayomi/models/download.dart';
import 'package:mangayomi/models/history.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/models/settings.dart';
import 'package:mangayomi/services/backup_password_storage.dart';

Future<String> writeLiveSyncBackupGlitch(
  Isar db,
  String directory, {
  required Map<String, String> glitchSettings,
  Future<String?> Function() password = BackupPasswordStorage.get,
}) async {
  final encrypted = db.settings.getSync(227)?.backupEncryptionEnabled ?? false;
  final secret = encrypted ? await password() : null;
  if (encrypted && secret == null) {
    throw StateError('Backup encryption password is unavailable');
  }
  await Directory(directory).create(recursive: true);
  final name = 'live_sync_${DateTime.now().microsecondsSinceEpoch}';
  final json = File('$directory/$name.backup.db');
  final pending = File('$directory/$name.backup.tmp');
  final result = File('$directory/$name.backup');
  try {
    final output = await json.open(mode: FileMode.write);
    try {
      await output.writeString('{"version":"2"');
      Future<void> rows<T>(
        String key,
        List<T> Function(int? last) fetch,
        Map<String, dynamic> Function(T) encode, {
        bool Function(T)? include,
      }) async {
        await output.writeString(',"$key":[');
        int? last;
        var first = true;
        while (true) {
          final values = fetch(last);
          if (values.isEmpty) break;
          final batch = StringBuffer();
          for (final value in values) {
            final data = encode(value);
            last = data['id'] as int;
            if (include != null && !include(value)) continue;
            batch.write('${first ? '' : ','}${jsonEncode(data)}');
            first = false;
          }
          await output.writeString(batch.toString());
        }
        await output.writeString(']');
      }

      await rows(
        'manga',
        (last) => db.mangas
            .where()
            .idGreaterThan(last ?? -9223372036854775808, include: last == null)
            .limit(32)
            .findAllSync(),
        (v) => v.toJson(),
        include: (v) => v.favorite == true,
      );
      await rows(
        'categories',
        (last) => db.categorys
            .where()
            .idGreaterThan(last ?? -9223372036854775808, include: last == null)
            .limit(32)
            .findAllSync(),
        (v) => v.toJson(),
      );
      await rows(
        'chapters',
        (last) => db.chapters
            .where()
            .idGreaterThan(last ?? -9223372036854775808, include: last == null)
            .limit(32)
            .findAllSync(),
        (v) => v.toJson(),
      );
      await rows(
        'downloads',
        (last) => db.downloads
            .where()
            .idGreaterThan(last ?? -9223372036854775808, include: last == null)
            .limit(32)
            .findAllSync(),
        (v) => v.toJson(),
      );
      await rows(
        'history',
        (last) => db.historys
            .where()
            .idGreaterThan(last ?? -9223372036854775808, include: last == null)
            .limit(32)
            .findAllSync(),
        (v) => v.toJson(),
      );
      await rows(
        'settings',
        (last) => db.settings
            .where()
            .idGreaterThan(last ?? -9223372036854775808, include: last == null)
            .limit(32)
            .findAllSync(),
        (v) => v.toJson(),
      );
      await output.writeString(',"glitch":${jsonEncode(glitchSettings)}');
      if (secret != null) {
        await output.writeString(
          ',"backupEncryptionPassword":${jsonEncode(secret)}',
        );
      }
      await output.writeString('}');
      await output.flush();
    } finally {
      await output.close();
    }
    final encoder = ZipFileEncoder(password: secret);
    encoder.create(pending.path, level: 1);
    try {
      await encoder.addFile(json);
    } finally {
      await encoder.close();
    }
    await pending.rename(result.path);
    return result.path;
  } finally {
    if (await json.exists()) await json.delete();
    if (await pending.exists()) await pending.delete();
  }
}

Future<void> pruneLiveSyncBackupsGlitch(String current) async {
  final backups = <File>[];
  await for (final entry in File(current).parent.list(followLinks: false)) {
    if (entry is File &&
        RegExp(r'^live_sync_\d+\.backup$')
            .hasMatch(entry.uri.pathSegments.last)) {
      backups.add(entry);
    }
  }
  backups.sort((a, b) => b.path.compareTo(a.path));
  for (final file in backups.skip(3)) {
    if (file.path != current) await file.delete();
  }
}
