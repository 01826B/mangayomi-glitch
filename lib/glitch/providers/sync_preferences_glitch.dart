import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mangayomi/models/sync_preference.dart';
import 'package:mangayomi/repositories/sync_preference_repository.dart';
import 'package:mangayomi/glitch/repositories/sync_preference_repository_glitch.dart';

Future<bool> updateSyncPreferenceGlitch(
  Ref ref,
  int id,
  void Function(SyncPreference) update,
) async {
  await syncPreferenceRepository.updateGlitch(id, update);
  if (ref.mounted) ref.invalidateSelf();
  return true;
}
