import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/eval/javascript/service.dart';
import 'package:mangayomi/models/source.dart';

const _packed =
    "eval(function(p,a,c,k,e,d){e=function(c){return c};if(!''.replace(/^/,String)){while(c--){d[c]=k[c]||c}k=[function(e){return d[e]}];e=function(){return'\\\\w+'};c=1};while(c--){if(k[c]){p=p.replace(new RegExp('\\\\b'+e(c)+'\\\\b','g'),k[c])}}return p}('0 1=2;',3,3,'var|x|42'.split('|'),0,{}))";

void main() {
  test(
    'unpackJs returns an empty string for input that is not packed',
    () async {
      final service = JsExtensionService(
        Source(id: 42, name: 'unpack')
          ..sourceCode =
              '''
      class DefaultExtension extends MProvider {
        getPopular(page) {
          return {list: [{name: JSON.stringify({
            plain: unpackJs("var a = 1;"),
            empty: unpackJs(""),
            packed: unpackJs("$_packed"),
          })}], hasNextPage: false};
        }
      }
    ''',
      );
      try {
        final popular = await service.getPopular(1);
        expect(jsonDecode(popular.list.single.name!), {
          'plain': '',
          'empty': '',
          'packed': 'var x=42;',
        });
      } finally {
        service.dispose();
      }
      await Future<void>.delayed(Duration.zero);
    },
  );
}
