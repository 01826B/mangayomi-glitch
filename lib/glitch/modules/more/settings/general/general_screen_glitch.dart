// ignore_for_file: invalid_use_of_protected_member
part of '../../../../../modules/more/settings/general/general_screen.dart';

extension _GeneralScreenGlitch on _GeneralStateScreen {
  void _listenWeightsGlitch() {
    ref.listen(algorithmWeightsStateProvider, (_, weights) {
      setState(() {
        _genre = weights.genre!;
        _setting = weights.setting!;
        _synopsis = weights.synopsis!;
        _theme = weights.theme!;
      });
    });
  }
}
