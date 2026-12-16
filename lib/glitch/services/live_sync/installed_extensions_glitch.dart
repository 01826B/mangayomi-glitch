import 'package:mangayomi/glitch/services/extension_repositories_glitch.dart';

import 'dart:convert';

import 'package:collection/collection.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:isar_community/isar.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/models/source.dart';
import 'package:mangayomi/providers/browse_state_provider.dart';
import 'package:mangayomi/services/fetch_sources_list.dart';
import 'package:mangayomi/glitch/services/live_sync/extension_preferences_glitch.dart';
import 'package:mangayomi/utils/log/logger.dart';

List<String> liveSyncInstalledExtensionsGlitch(Isar db) => [
  for (final s in db.sources.where().isAddedEqualTo(true).findAllSync())
    if (s.isAdded == true &&
        s.isLocal != true &&
        s.id != null &&
        !privateRepoGlitch(s.repo?.jsonUrl) &&
        s.repo?.jsonUrl != null)
      extensionPreferenceSourceGlitch(s),
]..sort();

typedef _IdentityGlitch = ({
  String language,
  String repo,
  int id,
  String lang,
  ItemType type,
});

_IdentityGlitch? _parse(dynamic value) {
  if (value is! String || utf8.encode(value).length > 4096) return null;
  try {
    final parts = jsonDecode(value);
    if (parts is! List || parts.length != 5 || parts.any((p) => p is! String)) {
      return null;
    }
    final id = int.tryParse(parts[2] as String);
    final type = ItemType.values.firstWhereOrNull((t) => t.name == parts[4]);
    if (id == null || type == null || privateRepoGlitch(parts[1] as String)) {
      return null;
    }
    return (
      language: parts[0] as String,
      repo: parts[1] as String,
      id: id,
      lang: parts[3] as String,
      type: type,
    );
  } catch (_) {
    return null;
  }
}

bool validLiveSyncInstalledExtensionsGlitch(dynamic value) =>
    value is List &&
    value.length <= 1000 &&
    value.every((v) => _parse(v) != null);

List<String> missingLiveSyncExtensionsGlitch(Isar db, List<String> wanted) {
  final local = liveSyncInstalledExtensionsGlitch(db).toSet();
  return wanted.where((v) => !local.contains(v)).toList();
}

Map<String, String> liveSyncExtensionVersionsGlitch(Isar db) => {
  for (final s in db.sources.where().isAddedEqualTo(true).findAllSync())
    if (s.isAdded == true &&
        s.isLocal != true &&
        s.id != null &&
        !privateRepoGlitch(s.repo?.jsonUrl) &&
        s.repo?.jsonUrl != null &&
        (s.version ?? '').isNotEmpty)
      extensionPreferenceSourceGlitch(s): s.version!,
};

final _versionGlitch = RegExp(r'^\d+(\.\d+){0,3}$');

bool validLiveSyncExtensionVersionsGlitch(dynamic value) =>
    value is Map &&
    value.length <= 1000 &&
    value.entries.every(
      (e) =>
          _parse(e.key) != null &&
          e.value is String &&
          (e.value as String).length <= 32 &&
          _versionGlitch.hasMatch(e.value as String),
    );

List<String> outdatedLiveSyncExtensionsGlitch(
  Isar db,
  Map<String, String> wanted,
) {
  final local = liveSyncExtensionVersionsGlitch(db);
  return [
    for (final e in wanted.entries)
      if (local[e.key] case final mine? when compareVersions(mine, e.value) < 0)
        e.key,
  ];
}

Future<void> installLiveSyncExtensionsGlitch(
  Ref ref,
  Isar db,
  List<String> wanted, {
  Map<String, String> versions = const {},
}) async {
  final groups = <(String, ItemType), List<_IdentityGlitch>>{};
  for (final identity in {
    ...missingLiveSyncExtensionsGlitch(db, wanted),
    ...outdatedLiveSyncExtensionsGlitch(db, versions),
  }) {
    final parsed = _parse(identity);
    if (parsed != null) {
      (groups[(parsed.repo, parsed.type)] ??= []).add(parsed);
    }
  }
  final proxy = ref.read(androidProxyServerStateProvider);
  for (final entry in groups.entries) {
    final (url, type) = entry.key;
    final repo = ref
        .read(extensionsRepoStateProvider(type))
        .firstWhereOrNull((r) => r.jsonUrl == url);
    if (repo == null) continue;
    final List<Source> listed;
    try {
      listed = await fetchRepoSources(repo: repo, itemType: type);
    } catch (e) {
      AppLogger.log(
        'LiveSync extensions: repository unavailable',
        logLevel: LogLevel.warning,
      );
      continue;
    }
    for (final want in entry.value) {
      final source = listed.firstWhereOrNull(
        (s) =>
            s.id == want.id &&
            (s.lang ?? '') == want.lang &&
            s.sourceCodeLanguage.name == want.language,
      );
      if (source == null || (source.sourceCodeUrl ?? '').isEmpty) continue;
      if (!runnableGlitch(source, type)) continue;
      final existing = db.sources.getSync(want.id);
      if (existing?.isAdded == true && existing!.itemType != type) continue;
      final mine = existing?.version;
      if (existing?.isAdded == true &&
          mine != null &&
          compareVersions(mine, source.version ?? '') >= 0) {
        continue;
      }
      try {
        await updateSource(source, proxy, repo, type);
      } catch (e) {
        AppLogger.log(
          'LiveSync extensions: installation failed',
          logLevel: LogLevel.warning,
        );
      }
    }
  }
}
