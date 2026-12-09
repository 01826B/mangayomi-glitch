import 'package:flutter/widgets.dart';
import 'package:go_router/go_router.dart';
import 'package:mangayomi/glitch/modules/novel/novel_chapter_host_glitch.dart';
import 'package:mangayomi/router/router.dart' show routeChild, transitionPage;

GoRoute novelReaderRouteGlitch(Widget Function(int chapterId) builder) =>
    GoRoute(
      path: '/novelReaderView',
      name: 'novelReaderView',
      pageBuilder: (context, state) => transitionPage(
        key: state.pageKey,
        child: routeChild<int>(
          route: 'novelReaderView',
          builder: (id) =>
              NovelChapterHostGlitch(chapterId: id, builder: builder),
          extra: state.extra,
        ),
      ),
    );
