import 'dart:async';

import 'package:mangayomi/models/video.dart' as vid;
import 'package:mangayomi/modules/anime/utils/track_list_builder.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:mangayomi/glitch/modules/anime/utils/subtitle_tracks_glitch.dart';

class _Player extends Fake implements Player {
  @override
  PlayerState state = const PlayerState();
}

void main() {
  test(
    'repeated/concurrent source selection loads once and keeps identity',
    () async {
      final player = _Player();
      final registry = subtitleTracksGlitch(player);
      final a = SubtitleTrack.uri('https://example.org/a.vtt', title: '사이트 자막');
      final b = SubtitleTrack.uri('https://example.org/b.vtt', title: '사이트 자막');
      final loaded = Completer<String>();
      var loads = 0;
      final selections = <SubtitleTrack>[];
      Future<void> apply(SubtitleTrack track) async => selections.add(track);
      Future<String> load(SubtitleTrack track) async {
        loads++;
        return track == a ? loaded.future : '2';
      }

      Future<void> select(SubtitleTrack track) =>
          registry.select(track, apply: apply, load: load);
      final first = select(a);
      final repeated = select(a);
      await Future<void>.delayed(Duration.zero);
      expect(loads, 1);
      loaded.complete('1');
      await Future.wait([first, repeated]);
      await select(SubtitleTrack.no());
      await select(a);
      expect(loads, 1);
      expect(selections.map((t) => t.id), ['1', '1', 'no', '1']);
      await select(b);
      final nativeA = const SubtitleTrack('1', '사이트 자막', null);
      final nativeB = const SubtitleTrack('2', '사이트 자막', null);
      expect([nativeA, nativeB, a, b].map(registry.canonical).toSet(), {a, b});
      expect(registry.selected(a, nativeA), isTrue);
      expect(registry.selected(b, nativeA), isFalse);
      expect(registry.selected(nativeB, nativeA), isFalse);
      player.state = PlayerState(tracks: Tracks(subtitle: [nativeA, nativeB]));
      final options = buildUniqueSubtitleOptions(
        player: player,
        videos: [
          vid.Video(
            'video',
            'auto',
            'video',
            subtitles: [
              vid.Track(file: a.id, label: a.title),
              vid.Track(file: b.id, label: b.title),
            ],
          ),
        ],
        isLocal: false,
      );
      expect(options.map((o) => o.subtitle!.id).toSet(), {'no', a.id, b.id});
      expect(options.length, 3);
      expect(
        options.where((o) => registry.selected(o.subtitle, nativeA)).length,
        1,
      );
      registry.reset();
      await select(a);
      expect(loads, 3);
    },
  );

  test(
    'media replacement invalidates queued loads and failures allow retry',
    () async {
      final registry = SubtitleTracksGlitch();
      final source = SubtitleTrack.data('subtitle data');
      final oldLoad = Completer<String>();
      final selected = <SubtitleTrack>[];
      Future<void> apply(SubtitleTrack t) async => selected.add(t);
      final old = registry.select(
        source,
        apply: apply,
        load: (_) => oldLoad.future,
      );
      await Future<void>.delayed(Duration.zero);
      registry.reset();
      oldLoad.complete('1');
      await old;
      expect(selected, isEmpty);
      await expectLater(
        registry.select(source, apply: apply, load: (_) async => 'no'),
        throwsStateError,
      );
      await registry.select(source, apply: apply, load: (_) async => '2');
      expect(selected.single.id, '2');
    },
  );
}
