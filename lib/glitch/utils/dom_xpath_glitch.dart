part of '../../utils/extensions/dom_extensions.dart';

final _bareAttributeTestGlitch = RegExp(r'@([\w:-]+)(?=\s*(?:\]|and\b|or\b))');

String xpathExpressionGlitch(String xpath) => xpath.replaceAllMapped(
  _bareAttributeTestGlitch,
  (m) => "@${m[1]}!='\u0000'",
);

List<String> xpathGlitch(Element element, String xpath) => [
  for (final value in HtmlXPath.node(
    element,
  ).query(xpathExpressionGlitch(xpath)).attrs)
    if (value != null) value.trim(),
];

String? xpathFirstGlitch(Element element, String xpath) =>
    HtmlXPath.node(element).query(xpathExpressionGlitch(xpath)).attr;
