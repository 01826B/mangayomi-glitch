import 'dart:async';

import 'package:shiori/shiori.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mangayomi/glitch/modules/novel/utils/novel_measured_paginator_glitch.dart';
import 'package:mangayomi/modules/novel/utils/novel_paginator.dart';
import 'package:mangayomi/providers/l10n_providers.dart';

class NovelPaginationControllerGlitch {
  static const _empty = NovelPaginationResult(
    pages: [''],
    blockToPageMap: {},
    totalBlocks: 0,
  );
  static Future<void> _turn = Future.value();
  VoidCallback? _release;
  int _generation = 0;
  bool _pending = false;
  bool _failed = false;

  bool get pending => _pending;
  bool get failed => _failed;

  NovelPaginationResult request({
    required BuildContext context,
    NovelPaginationResult? prepared,
    bool reportErrors = true,
    required String html,
    required double width,
    required double height,
    required Widget Function(String) pageBuilder,
    required ValueChanged<NovelPaginationResult> onComplete,
  }) {
    final generation = ++_generation;
    _release?.call();
    _pending = prepared == null;
    _failed = false;
    if (prepared != null) return prepared;
    final previous = _turn;
    final turn = Zone.root.run(Completer<void>.new);
    _turn = turn.future;
    _release = () {
      if (!turn.isCompleted) turn.complete();
    };
    Future<NovelPaginationResult>(() async {
          await previous;
          if (generation != _generation || !context.mounted) return _empty;
          return paginateNovelMeasuredGlitch(
            context: context,
            html: html,
            width: width,
            height: height,
            pageBuilder: pageBuilder,
            cancelled: () => generation != _generation || !context.mounted,
          );
        })
        .whenComplete(_release!)
        .then(
          (result) {
            if (generation != _generation || !context.mounted) return;
            _pending = false;
            onComplete(result);
          },
          onError: (Object error, StackTrace stack) {
            if (generation != _generation || !context.mounted) return;
            _pending = false;
            _failed = true;
            if (reportErrors) {
              FlutterError.reportError(
                FlutterErrorDetails(exception: error, stack: stack),
              );
            }
            onComplete(_empty);
          },
        );
    return _empty;
  }

  Widget? status(BuildContext context, VoidCallback retry) {
    if (_pending) return const ShioriLoading();
    if (_failed) {
      return Center(
        child: TextButton(onPressed: retry, child: Text(context.l10n.retry)),
      );
    }
    return null;
  }

  void dispose() {
    _generation++;
    _release?.call();
  }
}
