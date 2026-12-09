import 'package:mangayomi/models/source.dart';
import 'package:mangayomi/services/extension_preferences_service.dart';

dynamic getPreferenceValueGlitch(Source source, String key) {
  try {
    return getPreferenceValue(source.id!, key, source: source);
  } on String catch (message) {
    throw StateError('$message: $key');
  }
}
