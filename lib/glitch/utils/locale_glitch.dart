import 'package:flutter/widgets.dart';

extension LocaleContextGlitch on BuildContext {
  bool get koGlitch => Localizations.localeOf(this).languageCode == 'ko';
}
