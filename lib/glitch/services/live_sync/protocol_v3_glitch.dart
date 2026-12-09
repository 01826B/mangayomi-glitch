import 'dart:convert';

import 'package:mangayomi/glitch/repositories/live_sync_journal_glitch.dart';

Map<String, dynamic> liveSyncBatchV3Glitch(
  LiveSyncJournalGlitch journal,
  List<Map<String, dynamic>> mutations,
) {
  final groups = <Map<String, dynamic>>[];
  String? previousIdentity;
  for (final mutation in mutations) {
    final identity = {
      for (final key in ['entity', 'generation', 'work_generation'])
        if (mutation.containsKey(key)) key: mutation[key],
    };
    final encodedIdentity = jsonEncode(identity);
    if (previousIdentity != encodedIdentity) {
      groups.add({...identity, 'changes': <Map<String, dynamic>>[]});
      previousIdentity = encodedIdentity;
    }
    (groups.last['changes'] as List).add({
      for (final entry in mutation.entries)
        if (!identity.containsKey(entry.key) && entry.key != 'device_seq')
          entry.key: entry.value,
    });
  }
  final saved = journal.getSync('control', 'batch_sequence_v3');
  final sequence = saved == null
      ? BigInt.zero
      : BigInt.parse(jsonDecode(saved.data) as String);
  final next = '${sequence + BigInt.one}';
  journal.records.putSync(journal.row('control', 'batch_sequence_v3', next));
  final cursor = journal.getSync('control', 'cursor');
  return {
    'id': liveSyncIDGlitch(),
    'sequence': next,
    'cursor': cursor == null ? '' : jsonDecode(cursor.data),
    if (journal.getSync('control', 'library_epoch') case final epoch?)
      'library_epoch': jsonDecode(epoch.data),
    'groups': groups,
  };
}
