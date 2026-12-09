import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/glitch/services/live_sync/setting_start_glitch.dart';

void main() {
  test(
    'reads fresh server settings across snapshot pages without uploading',
    () async {
      final requests = <Map<String, dynamic>>[];
      final server = {
        'entity': {'kind': 'settings', 'url': 'glitch'},
        'fields': {
          'preference.sni_fragmentation': {
            'value': {'value': true},
          },
        },
      };
      final result = await fetchLiveSyncSettingsGlitch((body) async {
        requests.add(body);
        return requests.length == 1
            ? {'items': [], 'next_page': 'next'}
            : {
                'items': [server],
                'next_page': '',
              };
      });
      expect(result, server);
      expect(requests[1]['id'], requests[0]['id']);
      expect(requests[1]['page'], 'next');
      expect(
        requests.every((r) => r.keys.every((k) => ['id', 'page'].contains(k))),
        isTrue,
      );
    },
  );
  test(
    'missing settings preserve local defaults, errors do not become defaults',
    () async {
      expect(
        await fetchLiveSyncSettingsGlitch(
          (_) async => {'items': [], 'next_page': ''},
        ),
        isEmpty,
      );
      await expectLater(
        fetchLiveSyncSettingsGlitch((_) async => throw StateError('offline')),
        throwsStateError,
      );
      await expectLater(
        fetchLiveSyncSettingsGlitch(
          (_) async => {'items': [], 'next_page': 'loop'},
        ),
        throwsException,
      );
    },
  );
}
