import 'package:html/dom.dart';
import 'package:html/parser.dart' as html;

class DocumentParserGlitch {
  Object? _input;
  Document? _document;

  Document parse(dynamic input) {
    if (_document != null && input == _input) return _document!;
    final document = html.parse(input);
    _input = input;
    return _document = document;
  }

  void clear() {
    _input = null;
    _document = null;
  }
}
