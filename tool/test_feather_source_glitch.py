import json
from pathlib import Path
import plistlib
import subprocess
import tempfile
import zipfile

base = 'https://example.com/mangayomi'
with tempfile.TemporaryDirectory() as temp:
    root = Path(temp)
    for display, build, numeric in [
        ('0.9.129', '12830', '0.9.129'),
        ('0.9.130', '12831', '0.9.130'),
        ('0.10.131', '12832', '0.10.131'),
    ]:
        ipa = root / f'mangayomi-glitch-v{display}-ios-unsigned.ipa'
        with zipfile.ZipFile(ipa, 'w') as archive:
            archive.writestr('Payload/Runner.app/Info.plist', plistlib.dumps({
                'CFBundleIdentifier': 'me.espr.mangayomi',
                'CFBundleShortVersionString': numeric,
                'CFBundleVersion': build, 'MinimumOSVersion': '16.2',
            }))
        alt = subprocess.check_output(['sh', 'tool/altstore_source_glitch.sh',
                                      str(root), base, display, build])
        (root / 'altstore.json').write_bytes(alt)
        feed = json.loads(subprocess.check_output(['sh', 'tool/feather_source_glitch.sh',
                                                  str(root / 'altstore.json')]))
        app = feed['apps'][0]
        version = app['versions'][0]
        assert json.loads(alt)['apps'][0]['versions'][0]['version'] == numeric
        assert app['version'] == version['version'] == display
        assert app['buildVersion'] == version['buildVersion'] == build
        assert app['downloadURL'] == version['downloadURL'] == f'{base}/{ipa.name}'
        assert app['size'] == version['size'] == ipa.stat().st_size
        assert app['bundleIdentifier'] == 'me.espr.mangayomi'
        assert version['minOSVersion'] == '16.2'
        ipa.unlink()
    subprocess.run(['sh', 'tool/pages_index_glitch.sh', str(root), base,
                    display, 'https://example.com/obtainium'], check=True)
    html = (root / 'index.html').read_text()
    assert html.index('<b>AltStore</b>') < html.index('<b>Feather</b>') < html.index('<b>SideStore</b>')
    assert f'href="feather://source/{base}/feather.json"' in html
    invalid = json.loads(alt)
    invalid['apps'][0]['versions'][0]['marketingVersion'] = '0.9.9-glitch.129'
    (root / 'legacy.json').write_text(json.dumps(invalid))
    result = subprocess.run(['sh', 'tool/feather_source_glitch.sh', str(root / 'legacy.json')], capture_output=True)
    assert result.returncode != 0
    del invalid['apps'][0]['versions'][0]['marketingVersion']
    (root / 'invalid.json').write_text(json.dumps(invalid))
    result = subprocess.run(['sh', 'tool/feather_source_glitch.sh', str(root / 'invalid.json')], capture_output=True)
    assert result.returncode != 0
print('PASS: AltStore IPA identity; major.minor.glitchpatch versions and legacy rejection, build, links and missing-version rejection')
