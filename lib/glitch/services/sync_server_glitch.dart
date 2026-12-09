import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mangayomi/providers/sync_progress_provider.dart';
import 'package:mangayomi/providers/sync_providers.dart';
import 'package:mangayomi/glitch/services/live_sync/account_glitch.dart';
import 'package:mangayomi/glitch/services/sync/sync_worker_glitch.dart';
import 'package:mangayomi/services/background_work/background_work.dart';

bool glitchSyncAlreadyRunning(Ref ref, int syncId) =>
    ref.read(syncProgressProvider(syncId: syncId)).active;

Future<LiveSyncAccountGlitch?> glitchBeginLegacySync(
  Ref ref, {
  required bool bypassRestoreGuard,
}) async {
  final liveSync = ref.read(liveSyncAccountProviderGlitch.notifier);
  if (!await liveSync.beginLegacy()) return null;
  if (!ref.mounted ||
      (!bypassRestoreGuard && ref.read(restoreSyncGuardProvider))) {
    liveSync.endLegacy();
    return null;
  }
  return liveSync;
}

Future<void> glitchEndLegacySync(
  LiveSyncAccountGlitch liveSync,
  void Function() finishProgress,
) async {
  try {
    await GlitchSyncWorker.stopActive();
  } finally {
    try {
      BackgroundWork.end(BackgroundWorkKind.sync);
    } finally {
      try {
        finishProgress();
      } finally {
        liveSync.endLegacy();
      }
    }
  }
}
