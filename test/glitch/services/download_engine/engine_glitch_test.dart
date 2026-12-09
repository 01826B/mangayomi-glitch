import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/glitch/services/download_engine/engine_glitch.dart';
import 'package:mangayomi/glitch/models/download_job_glitch.dart';
import 'package:mangayomi/models/chapter.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/repositories/download_repository.dart';

import '../../repositories/download_queue_database_glitch.dart';
import 'wait_glitch.dart';

void main() {
  final database = DownloadQueueDatabaseGlitch();
  late DateTime clock;
  late DownloadNetworkGlitch network;
  late List<String> log;
  late Map<int, Completer<void>> gates;
  late Map<int, Completer<void>> prepares;
  late Map<int, List<Object>> faults;
  DownloadEngineGlitch? engine;

  Future<void> add(
    int id, {
    int manga = 1,
    ItemType type = ItemType.manga,
  }) async {
    final isar = database.isar;
    isar.writeTxnSync(() {
      if (isar.mangas.getSync(manga) == null) {
        isar.mangas.putSync(
          Manga(
            id: manga,
            source: 'source$manga',
            author: '',
            artist: '',
            genre: const [],
            imageUrl: '',
            lang: 'en',
            link: '',
            name: 'n',
            status: Status.ongoing,
            description: '',
            sourceId: manga,
            itemType: type,
          ),
        );
      }
      final chapter = Chapter(id: id, mangaId: manga, name: 'c$id');
      isar.chapters.putSync(chapter);
      chapter.manga.value = isar.mangas.getSync(manga);
      chapter.manga.saveSync();
    });
    await downloadRepository.enqueue(database.isar.chapters.getSync(id)!);
  }

  DownloadEngineGlitch build({
    int concurrent = 2,
    bool wifiOnly = false,
    int ahead = 0,
    bool parallel = false,
  }) => engine = DownloadEngineGlitch(
    prepareAhead: () => ahead,
    transferParallel: () => parallel,
    limits: () => (concurrent: concurrent, delaySeconds: 0, wifiOnly: wifiOnly),
    network: () => network,
    now: () => clock,
    runner: (run) async {
      if (run.prepareOnly) {
        log.add('prepare ${run.job.id}');
        await run.stage(DownloadStageGlitch.preparing);
        final hold = prepares[run.job.id];
        if (hold != null) await hold.future;
        await run.plan('plan');
        throw const DownloadPreparedGlitch();
      }
      log.add('start ${run.job.id}');
      await run.stage(DownloadStageGlitch.transferring);
      final fault = faults[run.job.id];
      if (fault != null && fault.isNotEmpty) throw fault.removeAt(0);
      final gate = gates[run.job.id];
      if (gate != null) {
        final remove = run.onCancel(() {
          if (!gate.isCompleted) {
            gate.completeError(const DownloadCancelledGlitch());
          }
        });
        await gate.future;
        remove();
      }
      log.add('done ${run.job.id}');
    },
  );

  DownloadStageGlitch stage(int id) =>
      DownloadStageGlitch.of(downloadRepository.getById(id)!);

  setUp(() {
    clock = DateTime(2026, 11, 25, 12);
    network = (online: true, unmetered: true);
    log = [];
    gates = {};
    prepares = {};
    faults = {};
  });

  tearDown(() async {
    await engine?.close();
    engine = null;
  });

  test('one source runs serially and other sources fill the slots', () async {
    await add(1);
    await add(2);
    await add(3, manga: 2);
    gates[1] = Completer();
    gates[3] = Completer();
    final running = build();
    await running.start();
    await untilGlitch(() => running.activity.value.length == 2);
    expect(log, ['start 1', 'start 3']);
    expect(running.activity.value.keys, {1, 3});
    gates[1]!.complete();
    await untilGlitch(() => log.length == 5);
    expect(log, ['start 1', 'start 3', 'done 1', 'start 2', 'done 2']);
    gates[3]!.complete();
    await running.idle();
    expect([1, 2, 3].map(stage), everyElement(DownloadStageGlitch.complete));
  });

  test('preparation runs ahead of transfers when lanes are split', () async {
    for (final id in [1, 2, 3, 4]) {
      await add(id);
    }
    gates[1] = Completer();
    final running = build(concurrent: 1, ahead: 100);
    await running.start();
    await untilGlitch(
      () =>
          log.contains('start 1') &&
          [2, 3, 4].every(
            (id) => downloadRepository.getById(id)!.transferPlan == 'plan',
          ),
    );
    expect(log.where((entry) => entry.startsWith('prepare')), [
      'prepare 1',
      'prepare 2',
      'prepare 3',
      'prepare 4',
    ]);
    expect(log.where((entry) => entry.startsWith('start')), ['start 1']);
    expect(
      [2, 3, 4].map((id) => downloadRepository.getById(id)!.transferPlan),
      everyElement('plan'),
    );
    gates[1]!.complete();
    await running.idle();
    expect([1, 2, 3, 4].map(stage), everyElement(DownloadStageGlitch.complete));
  });

  test(
    'split transfers ignore the source lock when they may run together',
    () async {
      for (final id in [1, 2]) {
        await add(id);
        gates[id] = Completer();
      }
      final running = build(concurrent: 2, ahead: 100, parallel: true);
      await running.start();
      await untilGlitch(
        () => log.where((entry) => entry.startsWith('start')).length == 2,
      );
      expect(log.where((entry) => entry.startsWith('start')).toSet(), {
        'start 1',
        'start 2',
      });
      gates[1]!.complete();
      gates[2]!.complete();
      await running.idle();
    },
  );

  test('a novel skips the preparation lane and keeps its source serial even '
      'when transfers may run together', () async {
    await add(1, type: ItemType.novel);
    await add(2, type: ItemType.novel);
    gates[1] = Completer();
    final running = build(concurrent: 2, ahead: 100, parallel: true);
    await running.start();
    await untilGlitch(() => log.contains('start 1'));
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(log, ['start 1']);
    gates[1]!.complete();
    await running.idle();
    expect(log, ['start 1', 'done 1', 'start 2', 'done 2']);
    expect([1, 2].map(stage), everyElement(DownloadStageGlitch.complete));
  });

  test('the prepared backlog is bounded', () async {
    for (final id in [1, 2, 3, 4]) {
      await add(id);
    }
    gates[1] = Completer();
    final running = build(concurrent: 1, ahead: 1);
    await running.start();
    await untilGlitch(
      () =>
          log.contains('start 1') &&
          downloadRepository.getById(2)!.transferPlan == 'plan',
    );
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(log.where((entry) => entry.startsWith('prepare')).length, 2);
    gates[1]!.complete();
    await running.idle();
    expect([1, 2, 3, 4].map(stage), everyElement(DownloadStageGlitch.complete));
  });

  test('a transient failure waits, retries and then gives up', () async {
    await add(1);
    faults[1] = List.generate(
      downloadMaxAttemptsGlitch,
      (_) => StateError('boom'),
    );
    final running = build();
    await running.start();
    await running.idle();
    var row = downloadRepository.getById(1)!;
    expect(stage(1), DownloadStageGlitch.waiting);
    expect(row.detail, startsWith('retry|'));
    expect(row.detail, contains('boom'));
    expect(row.attempts, 1);
    expect(
      row.retryAt,
      clock.add(downloadBackoffGlitch(1)).millisecondsSinceEpoch,
    );
    running.wake();
    await running.idle();
    expect(log, ['start 1']);
    for (var attempt = 2; attempt <= downloadMaxAttemptsGlitch; attempt++) {
      clock = clock.add(const Duration(minutes: 10));
      running.wake();
      await running.idle();
    }
    row = downloadRepository.getById(1)!;
    expect(stage(1), DownloadStageGlitch.failed);
    expect(row.detail, contains('boom'));
    expect(row.failed, 1);
    expect(log.length, downloadMaxAttemptsGlitch);
  });

  test('a retry that succeeds completes and clears the counters', () async {
    await add(1);
    faults[1] = [const DownloadRetryGlitch('expired', refresh: true)];
    final running = build();
    await running.start();
    await running.idle();
    await running.store.plan(1, downloadRepository.getById(1)!.generation, 'p');
    expect(downloadRepository.getById(1)!.attempts, 1);
    clock = clock.add(const Duration(minutes: 1));
    running.wake();
    await running.idle();
    final row = downloadRepository.getById(1)!;
    expect(stage(1), DownloadStageGlitch.complete);
    expect(row.attempts, 0);
    expect(row.transferPlan, null);
  });

  test('a refresh fault drops the stored plan', () async {
    await add(1);
    await const DownloadStoreGlitchProbe().seed(1, 'stale');
    faults[1] = [const DownloadRetryGlitch('expired', refresh: true)];
    final running = build();
    await running.start();
    await running.idle();
    expect(downloadRepository.getById(1)!.transferPlan, null);
  });

  test('offline waits without spending attempts and resumes online', () async {
    await add(1);
    network = (online: false, unmetered: false);
    final running = build();
    await running.start();
    await running.idle();
    expect(log, isEmpty);
    expect(downloadRepository.getById(1)!.detail, 'network');
    expect(downloadRepository.getById(1)!.attempts, 0);
    network = (online: true, unmetered: false);
    running.wake();
    await running.idle();
    expect(stage(1), DownloadStageGlitch.complete);
  });

  test('a failure while offline is a network wait, not an attempt', () async {
    await add(1);
    faults[1] = [StateError('socket')];
    final running = build();
    gates[1] = Completer()..complete();
    network = (online: true, unmetered: true);
    await running.start();
    network = (online: false, unmetered: false);
    await running.idle();
    expect(downloadRepository.getById(1)!.detail, 'network');
    expect(downloadRepository.getById(1)!.attempts, 0);
  });

  test('wifi only waits on a metered network', () async {
    await add(1);
    network = (online: true, unmetered: false);
    final running = build(wifiOnly: true);
    await running.start();
    await running.idle();
    expect(downloadRepository.getById(1)!.detail, 'wifi');
    network = (online: true, unmetered: true);
    running.wake();
    await running.idle();
    expect(stage(1), DownloadStageGlitch.complete);
  });

  test('a running wifi-only job stops when the network turns metered and '
      'runs again on wifi', () async {
    await add(1);
    gates[1] = Completer();
    final running = build(wifiOnly: true);
    await running.start();
    await untilGlitch(() => log.contains('start 1'));
    network = (online: true, unmetered: false);
    running.wake();
    await running.idle();
    expect(stage(1), DownloadStageGlitch.waiting);
    expect(downloadRepository.getById(1)!.detail, 'wifi');
    expect(log, ['start 1']);
    gates.remove(1);
    network = (online: true, unmetered: true);
    running.wake();
    await running.idle();
    expect(log, ['start 1', 'start 1', 'done 1']);
    expect(stage(1), DownloadStageGlitch.complete);
  });

  test('the queue counts handed, blocked and backed-off rows as idle, not '
      'running or waiting-for-a-slot rows', () async {
    await add(1);
    await add(2);
    await add(3, manga: 2);
    gates[1] = Completer();
    final running = build(concurrent: 1);
    await running.store.wait(
      2,
      downloadRepository.getById(2)!.generation,
      DownloadWaitGlitch.retry,
      retryAt: clock.add(const Duration(minutes: 5)).millisecondsSinceEpoch,
    );
    await running.start();
    await untilGlitch(() => log.contains('start 1'));
    expect(running.queue.value.pending, {1, 2, 3});
    expect(running.queue.value.idle, 1);
    running.pause();
    await untilGlitch(() => running.queue.value.idle == 3);
    gates.remove(1);
    running.resume();
    await running.idle();
    expect(running.queue.value.pending, {2});
    expect(running.queue.value.idle, 1);
  });

  test('pause stops a running job and resume runs it again', () async {
    await add(1);
    gates[1] = Completer();
    final running = build();
    await running.start();
    await untilGlitch(
      () =>
          running.activity.value[1]?.stage == DownloadStageGlitch.transferring,
    );
    running.pause();
    await running.idle();
    expect(stage(1), DownloadStageGlitch.queued);
    expect(log, ['start 1']);
    gates.remove(1);
    running.resume();
    await running.idle();
    expect(stage(1), DownloadStageGlitch.complete);
  });

  test('a cancelled job stops and is not written again', () async {
    await add(1);
    gates[1] = Completer();
    final running = build();
    await running.start();
    await untilGlitch(
      () =>
          running.activity.value[1]?.stage == DownloadStageGlitch.transferring,
    );
    await downloadRepository.deleteAll([1]);
    running.cancel(1);
    await running.idle();
    expect(downloadRepository.getById(1), null);
    expect(log, ['start 1']);
  });

  test('a restarted request outlives the attempt it replaced', () async {
    await add(1);
    gates[1] = Completer();
    final running = build();
    await running.start();
    await untilGlitch(
      () =>
          running.activity.value[1]?.stage == DownloadStageGlitch.transferring,
    );
    final chapter = database.isar.chapters.getSync(1)!;
    await downloadRepository.deleteAll([1]);
    await downloadRepository.enqueue(chapter);
    running.cancel(1);
    gates.remove(1);
    await running.idle();
    expect(stage(1), DownloadStageGlitch.complete);
    expect(log, ['start 1', 'start 1', 'done 1']);
  });

  test('a job left mid-transfer by a dead process starts again', () async {
    await add(1);
    await const DownloadStoreGlitchProbe().phase(1, 'transferring');
    final running = build();
    await running.start();
    await running.idle();
    expect(stage(1), DownloadStageGlitch.complete);
  });

  test('a user pause keeps the row out of the queue', () async {
    await add(1);
    gates[1] = Completer();
    final running = build();
    await running.start();
    await untilGlitch(
      () =>
          running.activity.value[1]?.stage == DownloadStageGlitch.transferring,
    );
    await running.store.pause([1]);
    running.cancel(1);
    await running.idle();
    expect(stage(1), DownloadStageGlitch.paused);
    running.wake();
    await running.idle();
    expect(log, ['start 1']);
  });
}

class DownloadStoreGlitchProbe {
  const DownloadStoreGlitchProbe();

  Future<void> seed(int id, String plan) async {
    final row = downloadRepository.getById(id)!..transferPlan = plan;
    await downloadRepository.save(row);
  }

  Future<void> phase(int id, String phase) async {
    final row = downloadRepository.getById(id)!..phase = phase;
    await downloadRepository.save(row);
  }
}
