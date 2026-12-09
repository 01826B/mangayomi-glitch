import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:vm_service/vm_service.dart';
import 'package:vm_service/vm_service_io.dart';

Future<void> main(List<String> args) async {
  final wsUri = args[0];
  final serial = args[1];
  final swipes = int.parse(args.length > 2 ? args[2] : '12');
  final waitSeconds = int.parse(args.length > 3 ? args[3] : '20');
  final adb =
      '${Platform.environment['HOME']}/Library/Android/sdk/platform-tools/adb';

  final vm = await vmServiceConnectUri(wsUri);
  final vmInfo = await vm.getVM();
  final isoRef = vmInfo.isolates!.firstWhere(
    (i) => (i.name ?? '').contains('main'),
    orElse: () => vmInfo.isolates!.first,
  );
  final isoId = isoRef.id!;
  stderr.writeln('isolate: ${isoRef.name} ($isoId)');

  await vm.setVMTimelineFlags(['Dart', 'Embedder', 'GC']);
  await vm.clearVMTimeline();
  try {
    await vm.clearCpuSamples(isoId);
  } catch (e) {
    stderr.writeln('clearCpuSamples: $e');
  }
  final t0 = (await vm.getVMTimelineMicros()).timestamp!;

  for (var i = 0; i < swipes; i++) {
    final up = i < 3 || i.isEven;
    final y1 = up ? '1550' : '450';
    final y2 = up ? '450' : '1550';
    await Process.run(adb, [
      '-s', serial, 'shell', 'input', 'swipe', '600', y1, '600', y2, '90',
    ]);
    await Future<void>.delayed(const Duration(milliseconds: 700));
  }
  if (swipes == 0) {
    stderr.writeln('recording for $waitSeconds s, drive the screen now');
    await Future<void>.delayed(Duration(seconds: waitSeconds));
  }
  await Future<void>.delayed(const Duration(milliseconds: 800));
  final t1 = (await vm.getVMTimelineMicros()).timestamp!;
  final extent = t1 - t0;

  final timeline = await vm.getVMTimeline(
    timeOriginMicros: t0,
    timeExtentMicros: extent,
  );
  final events = (timeline.traceEvents ?? const <TimelineEvent>[])
      .map((e) => e.json!)
      .toList()
    ..sort(
      (a, b) => ((a['ts'] as int?) ?? 0).compareTo((b['ts'] as int?) ?? 0),
    );
  final nameCount = <String, int>{};
  final open = <String, List<(String, int)>>{};
  final completed = <(String, int, int)>[];
  for (final j in events) {
    final name = j['name'] as String?;
    final ph = j['ph'] as String?;
    final ts = j['ts'] as int?;
    if (name == null || ts == null) continue;
    nameCount[name] = (nameCount[name] ?? 0) + 1;
    final tid = '${j['pid']}/${j['tid']}';
    if (ph == 'X' && j['dur'] is int) {
      completed.add((name, ts, j['dur'] as int));
    } else if (ph == 'B') {
      open.putIfAbsent(tid, () => []).add((name, ts));
    } else if (ph == 'E') {
      final st = open[tid];
      if (st != null && st.isNotEmpty) {
        final (n, t) = st.removeLast();
        completed.add((n, t, ts - t));
      }
    }
  }
  if (args.length > 4) {
    final sink = File(args[4]).openWrite();
    for (final (name, ts, dur) in completed) {
      sink.writeln('{"n":${jsonEncode(name)},"ts":$ts,"dur":$dur}');
    }
    await sink.close();
    stderr.writeln('dumped ${completed.length} events to ${args[4]}');
  }
  final topNames = nameCount.entries.toList()
    ..sort((a, b) => b.value.compareTo(a.value));
  stdout.writeln(
    '--- most frequent event names: '
    '${topNames.take(30).map((e) => "${e.key}:${e.value}").join(", ")}',
  );

  final byName = <String, List<int>>{};
  final slowFrames = <(int, int)>[];
  for (final (name, ts, dur) in completed) {
    byName.putIfAbsent(name, () => []).add(dur);
    if (name == 'Frame' && dur > 16700) slowFrames.add((ts, dur));
  }
  String pct(List<int> v, double p) {
    final s = [...v]..sort();
    return (s[min(s.length - 1, (s.length * p).floor())] / 1000)
        .toStringAsFixed(1);
  }
  stdout.writeln('window: ${(extent / 1e6).toStringAsFixed(1)} s, swipes: $swipes');
  stdout.writeln('--- event durations (ms): count p50 p90 p99 max | >16.7ms >33ms');
  final interesting = byName.entries.toList()
    ..sort((a, b) => b.value.reduce(max).compareTo(a.value.reduce(max)));
  for (final e in interesting.take(30)) {
    final v = e.value;
    final over16 = v.where((d) => d > 16700).length;
    final over33 = v.where((d) => d > 33400).length;
    stdout.writeln(
      '${e.key.padRight(34).substring(0, 34)} ${v.length.toString().padLeft(5)} '
      '${pct(v, .5).padLeft(6)} ${pct(v, .9).padLeft(6)} ${pct(v, .99).padLeft(6)} '
      '${(v.reduce(max) / 1000).toStringAsFixed(1).padLeft(7)} | $over16 $over33',
    );
  }
  slowFrames.sort((a, b) => b.$2.compareTo(a.$2));
  stdout.writeln(
    '--- slowest UI frames (ms): '
    '${slowFrames.take(12).map((f) => (f.$2 / 1000).toStringAsFixed(1)).join(', ')}',
  );

  final vsyncs = completed
      .where((c) => c.$1 == 'VsyncProcessCallback')
      .map((c) => c.$2)
      .toList()
    ..sort();
  final gaps = <int>[];
  for (var i = 1; i < vsyncs.length; i++) {
    gaps.add(vsyncs[i] - vsyncs[i - 1]);
  }
  final buckets = <String, int>{
    '<6ms': 0, '6-10ms (120Hz)': 0, '10-14ms': 0, '14-20ms (60Hz)': 0,
    '20-40ms': 0, '>40ms (idle/gap)': 0,
  };
  for (final g in gaps) {
    final ms = g / 1000;
    final key = ms < 6
        ? '<6ms'
        : ms < 10
        ? '6-10ms (120Hz)'
        : ms < 14
        ? '10-14ms'
        : ms < 20
        ? '14-20ms (60Hz)'
        : ms < 40
        ? '20-40ms'
        : '>40ms (idle/gap)';
    buckets[key] = buckets[key]! + 1;
  }
  stdout.writeln('--- vsync-to-vsync gaps (${gaps.length}): '
      '${buckets.entries.map((e) => "${e.key}: ${e.value}").join(", ")}');
  var judder = 0;
  for (var i = 1; i + 1 < gaps.length; i++) {
    if (gaps[i] >= 12000 && gaps[i] <= 20000 && gaps[i - 1] < 10000 && gaps[i + 1] < 10000) {
      judder++;
    }
  }
  stdout.writeln('--- isolated 60Hz-length gaps inside 120Hz runs (judder): $judder');

  final rasterish = RegExp(
    r'Blur|Gaussian|Shadow|RenderPass|EntityPass|saveLayer|Texture|Decode|Upload|Glyph|Clip|Mask|Filter|Compress|Alloc|Pipeline|Shader|Draw',
  );
  final rasterNames = nameCount.entries
      .where((e) => rasterish.hasMatch(e.key))
      .toList()
    ..sort((a, b) => b.value.compareTo(a.value));
  stdout.writeln(
    '--- raster-related event counts: '
    '${rasterNames.take(40).map((e) => "${e.key}:${e.value}").join(", ")}',
  );
  final draws = completed.where((c) => c.$1 == 'GPURasterizer::Draw').toList()
    ..sort((a, b) => b.$3.compareTo(a.$3));
  stdout.writeln('--- slowest raster frames: nested event totals (ms)');
  for (final (_, ts, dur) in draws.take(8)) {
    final inside = <String, int>{};
    final counts = <String, int>{};
    for (final (n, t, d) in completed) {
      if (n == 'GPURasterizer::Draw') continue;
      if (t >= ts && t + d <= ts + dur) {
        inside[n] = (inside[n] ?? 0) + d;
        counts[n] = (counts[n] ?? 0) + 1;
      }
    }
    final top = inside.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    stdout.writeln(
      '  frame ${(dur / 1000).toStringAsFixed(1)}ms: '
      '${top.take(7).map((e) => "${e.key} ${(e.value / 1000).toStringAsFixed(1)}x${counts[e.key]}").join(" | ")}',
    );
  }
  final decodes = completed.where((c) => c.$1.contains('Decompress') || c.$1.contains('Decode')).toList();
  var overlapping = 0;
  for (final (_, ts, dur) in draws.where((d) => d.$3 > 12000)) {
    if (decodes.any((d) => d.$2 < ts + dur && d.$2 + d.$3 > ts)) overlapping++;
  }
  stdout.writeln(
    '--- raster frames >12ms: ${draws.where((d) => d.$3 > 12000).length}, '
    'of which overlapping an image decode: $overlapping',
  );

  try {
    final cpu = await vm.getCpuSamples(isoId, t0, extent);
    final funcs = cpu.functions ?? const <ProfileFunction>[];
    String nameOf(int i) {
      final f = funcs[i].function;
      if (f is FuncRef) {
        final owner = f.owner;
        final ownerName = owner is ClassRef ? '${owner.name}.' : '';
        final lib = f.location?.script?.uri ?? '';
        final short = lib.replaceFirst('package:', '').split('/').last;
        return '$ownerName${f.name} [$short]';
      }
      if (f is NativeFunction) return 'native ${f.name}';
      return f.toString();
    }
    final inclusive = <int, int>{};
    final exclusive = <int, int>{};
    var total = 0;
    for (final s in cpu.samples ?? const <CpuSample>[]) {
      final stack = s.stack;
      if (stack == null || stack.isEmpty) continue;
      total++;
      exclusive[stack.first] = (exclusive[stack.first] ?? 0) + 1;
      for (final f in stack.toSet()) {
        inclusive[f] = (inclusive[f] ?? 0) + 1;
      }
    }
    stdout.writeln(
      '--- cpu samples on UI isolate: $total (period ${cpu.samplePeriod} us)',
    );
    void top(String title, Map<int, int> m, int n) {
      final sorted = m.entries.toList()
        ..sort((a, b) => b.value.compareTo(a.value));
      stdout.writeln('--- $title');
      for (final e in sorted.take(n)) {
        final p = (100 * e.value / max(total, 1)).toStringAsFixed(1);
        stdout.writeln('${p.padLeft(5)}%  ${nameOf(e.key)}');
      }
    }
    top('inclusive (top 45)', inclusive, 45);
    top('exclusive (top 25)', exclusive, 25);
  } catch (e) {
    stdout.writeln('cpu samples unavailable: $e');
  }
  await vm.dispose();
}
