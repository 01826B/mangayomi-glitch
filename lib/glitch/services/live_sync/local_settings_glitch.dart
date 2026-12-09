const liveSyncLocalSettingGroupsGlitch = {
  'manga_upscale',
  'extension_upscale',
  'upscale_options',
  'download_upscale',
  'remote_upscale',
};

bool liveSyncLocalSettingGlitch(String key) =>
    liveSyncLocalSettingGroupsGlitch.contains(key.split('.').first);

bool liveSyncLocalMutationGlitch(Map mutation, Map entity) =>
    entity['kind'] == 'settings' &&
    entity['url'] == 'glitch' &&
    mutation['field'] is String &&
    (mutation['field'] as String).startsWith('preference.') &&
    (liveSyncLocalSettingGlitch(
          (mutation['field'] as String).substring('preference.'.length),
        ) ||
        mutation['field'] == 'preference.video_enhance');

Map<String, dynamic>? liveSyncVideoEnhanceGlitch(Map<String, dynamic> fields) {
  Map<String, dynamic>? result;
  var revision = BigInt.from(-1);
  for (final key in ['video_enhance', 'client.video_enhance']) {
    final field = fields['preference.$key'];
    if (field is! Map || field['value'] is! Map) continue;
    final value = field['value']['value'];
    final next = BigInt.tryParse('${field['revision']}');
    if (value is! Map || value['overlay'] is! bool || next == null) continue;
    if (next >= revision) {
      result = {'overlay': value['overlay']};
      revision = next;
    }
  }
  return result;
}
