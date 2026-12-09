part of '../../utils/extensions/dom_extensions.dart';

String attrValueGlitch(String serialized) => serialized
    .replaceAll('&quot;', '"')
    .replaceAll('&nbsp;', ' ')
    .replaceAll('&amp;', '&');
