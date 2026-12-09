import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/services/http/doh/doh_resolver.dart';

void main() {
  test('failed lookups are remembered briefly, results pass through', () {
    expect(dohCachedGlitch('a.test:1'), isNull);
    expect(dohRememberGlitch('a.test:1', ['1.2.3.4']), ['1.2.3.4']);
    expect(dohCachedGlitch('a.test:1'), isNull);
    expect(dohRememberGlitch('b.test:1', []), isEmpty);
    expect(dohCachedGlitch('b.test:1'), isEmpty);
  });
}
