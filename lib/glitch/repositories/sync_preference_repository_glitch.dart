import 'package:mangayomi/repositories/db.dart';
import 'package:mangayomi/models/sync_preference.dart';
import 'package:mangayomi/repositories/db_write_queue.dart';
import 'package:mangayomi/repositories/sync_preference_repository.dart';

extension SyncPreferenceRepositoryGlitch on SyncPreferenceRepository {
  Future<void> updateGlitch(int id, void Function(SyncPreference) update) =>
      dbWriteQueue.run(
        () => isar.writeTxnSync(() {
          final value = getById(id) ?? SyncPreference(syncId: id);
          update(value);
          isar.syncPreferences.putSync(value);
        }),
      );
}
