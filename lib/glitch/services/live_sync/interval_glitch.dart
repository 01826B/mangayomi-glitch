import 'dart:convert';
import 'dart:io';

import 'package:mangayomi/glitch/services/atomic_json_glitch.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mangayomi/repositories/db_write_queue.dart';
import 'package:path_provider/path_provider.dart';

class LiveSyncIntervalGlitch {
  const LiveSyncIntervalGlitch({this.enabled = false, this.minutes = 5});
  final bool enabled;
  final int minutes;

  factory LiveSyncIntervalGlitch.fromJson(Map<String, dynamic> json) {
    final minutes = json['minutes'];
    if (json['enabled'] is! bool ||
        minutes is! int ||
        minutes < 1 ||
        minutes > 1440) {
      throw const FormatException('Invalid sync interval');
    }
    return LiveSyncIntervalGlitch(
      enabled: json['enabled'] as bool,
      minutes: minutes,
    );
  }
}

final liveSyncIntervalFileProviderGlitch = Provider<Future<File>>(
  (ref) async => File(
    '${(await getApplicationSupportDirectory()).path}/glitch_live_sync_interval.json',
  ),
);

final liveSyncIntervalProviderGlitch =
    AsyncNotifierProvider<
      LiveSyncIntervalControllerGlitch,
      LiveSyncIntervalGlitch
    >(LiveSyncIntervalControllerGlitch.new, retry: (_, _) => null);

class LiveSyncIntervalControllerGlitch
    extends AsyncNotifier<LiveSyncIntervalGlitch> {
  @override
  Future<LiveSyncIntervalGlitch> build() async {
    final file = await ref.watch(liveSyncIntervalFileProviderGlitch);
    if (!await file.exists()) return const LiveSyncIntervalGlitch();
    return LiveSyncIntervalGlitch.fromJson(
      jsonDecode(await file.readAsString()) as Map<String, dynamic>,
    );
  }

  final _writes = DbWriteQueue();

  Future<void> save({required bool enabled, required int minutes}) async {
    final config = LiveSyncIntervalGlitch.fromJson({
      'enabled': enabled,
      'minutes': minutes,
    });
    final result = _writes.run(() async {
      if (state.value?.enabled == enabled && state.value?.minutes == minutes) {
        return;
      }
      final file = await ref.read(liveSyncIntervalFileProviderGlitch);
      await writeJsonFileGlitch(file, {'enabled': enabled, 'minutes': minutes});
      if (ref.mounted) state = AsyncData(config);
    });
    await result;
  }
}
