import 'package:mangayomi/glitch/utils/locale_glitch.dart';
import 'package:shiori/shiori.dart';
import 'package:material_ui/material_ui.dart';

enum TranslateStageGlitch {
  waiting,
  preparing,
  recognizing,
  translating,
  ready,
  failed,
}

final translateQueueStatusGlitch = ValueNotifier<List<TranslateStageGlitch>>(
  [],
);

final translateForegroundGlitch = ValueNotifier<int>(0);

TranslateStageGlitch translateStageFromGlitch(String stage) => switch (stage) {
  'translate' => TranslateStageGlitch.translating,
  _ => TranslateStageGlitch.recognizing,
};

Color translateStageColorGlitch(TranslateStageGlitch stage) => switch (stage) {
  TranslateStageGlitch.waiting =>
    Colors.amber, // shiori: status on the image scrim
  TranslateStageGlitch.preparing =>
    Colors.amberAccent, // shiori: status on the image scrim
  TranslateStageGlitch.recognizing => ShioriStatusColors.processing,
  TranslateStageGlitch.translating =>
    Colors.purpleAccent, // shiori: status on the image scrim
  TranslateStageGlitch.ready => ShioriStatusColors.ready,
  TranslateStageGlitch.failed => ShioriStatusColors.failed,
};

String translateStageLabelGlitch(TranslateStageGlitch stage, bool ko) =>
    switch (stage) {
      TranslateStageGlitch.waiting => ko ? '대기' : 'Waiting',
      TranslateStageGlitch.preparing => ko ? '준비' : 'Preparing',
      TranslateStageGlitch.recognizing => ko ? '글자 인식' : 'Recognizing',
      TranslateStageGlitch.translating => ko ? '번역' : 'Translating',
      TranslateStageGlitch.ready => ko ? '완료' : 'Done',
      TranslateStageGlitch.failed => ko ? '실패' : 'Failed',
    };

class TranslateStatusGlitch extends StatelessWidget {
  const TranslateStatusGlitch({required this.current, super.key});
  final TranslateStageGlitch current;

  @override
  Widget build(BuildContext context) {
    final ko = context.koGlitch;
    return ValueListenableBuilder<List<TranslateStageGlitch>>(
      valueListenable: translateQueueStatusGlitch,
      builder: (context, stages, _) => Semantics(
        label: ko
            ? '번역 ${translateStageLabelGlitch(current, ko)}, 미리 처리 ${stages.length}개 중 ${stages.where((s) => s == TranslateStageGlitch.ready).length}개 완료'
            : 'Translation ${translateStageLabelGlitch(current, ko)}, ${stages.where((s) => s == TranslateStageGlitch.ready).length} of ${stages.length} ahead done',
        child: ShioriStatusPill(
          children: [
            ShioriStatusDot(
              translateStageColorGlitch(current),
              key: const ValueKey('translate-current-stage'),
            ),
            if (stages.isNotEmpty)
              ShioriStatusDots([
                for (final stage in stages) translateStageColorGlitch(stage),
              ]),
          ],
        ),
      ),
    );
  }
}
