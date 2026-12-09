import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:html/parser.dart' show parse;
import 'package:mangayomi/eval/javascript/service.dart';
import 'package:mangayomi/models/source.dart';
import 'package:mangayomi/utils/extensions/dom_extensions.dart';

const _html =
    '<html><body><div id="a" class="c1 c2" data-x="1">'
    '<a href="/x">L</a></div><p>para</p><div>nodata</div></body></html>';

void main() {
  test('xpath skips nodes without the attribute', () {
    expect(parse(_html).xpath('//div/@id'), ['a']);
    expect(parse(_html).xpathFirst('//div/@id'), 'a');
  });

  test('xpath returns a single match as a one-element list', () {
    expect(parse(_html).xpath('//p/text()'), ['para']);
    expect(parse(_html).xpath('//div[1]/@id'), ['a']);
    expect(parse(_html).xpath('//div[2]/text()'), ['nodata']);
    expect(parse(_html).xpath('//span'), isEmpty);
  });

  test('xpath accepts attribute existence predicates', () {
    expect(parse(_html).xpath('//div[@id]/@class'), ['c1 c2']);
    expect(parse(_html).xpath('//div[@id and @data-x]/@id'), ['a']);
    expect(parse(_html).xpath('//div[@missing]/@id'), isEmpty);
    expect(parse(_html).xpathFirst('//div[@data-x]/@class'), 'c1 c2');
    expect(parse(_html).xpath('//div[@id="a"]/@class'), ['c1 c2']);
    final body = parse(_html).selectFirst('body')!;
    expect(body.xpath('//div[@id]/@class'), ['c1 c2']);
    expect(body.xpathFirst('//div[@id]/@class'), 'c1 c2');
  });

  test('xpathExpressionGlitch leaves comparisons alone', () {
    expect(xpathExpressionGlitch("//a[@href='x']"), "//a[@href='x']");
    expect(xpathExpressionGlitch('//a[@href]'), "//a[@href!='\u0000']");
    expect(
      xpathExpressionGlitch("//a[@href and @rel='x']"),
      "//a[@href!='\u0000' and @rel='x']",
    );
  });

  test('JS Document and Element xpath reach the same results', () async {
    final service = JsExtensionService(
      Source(id: 40, name: 'xpath')
        ..sourceCode =
            '''
      class DefaultExtension extends MProvider {
        getPopular(page) {
          const doc = new Document('$_html');
          const body = doc.selectFirst("body");
          return {list: [{name: JSON.stringify({
            missing: doc.xpath("//div/@id"),
            single: doc.xpath("//p/text()"),
            predicate: doc.xpath("//div[@id]/@class"),
            first: doc.xpathFirst("//div[@id]/@class"),
            element: body.xpath("//div[@id]/@class"),
            elementFirst: body.xpathFirst("//div[1]/@id"),
            none: body.xpath("//span"),
          })}], hasNextPage: false};
        }
      }
    ''',
    );
    try {
      final popular = await service.getPopular(1);
      expect(jsonDecode(popular.list.single.name!), {
        'missing': ['a'],
        'single': ['para'],
        'predicate': ['c1 c2'],
        'first': 'c1 c2',
        'element': ['c1 c2'],
        'elementFirst': 'a',
        'none': [],
      });
    } finally {
      service.dispose();
    }
    await Future<void>.delayed(Duration.zero);
  });
}
