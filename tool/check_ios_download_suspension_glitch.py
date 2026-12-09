import json
import os
import pathlib
import signal
import subprocess
import sys
import time
import urllib.request
import zipfile

bundle = sys.argv[1]
device = os.environ.get('GLITCH_TEST_SIMULATOR', 'booted')
started = time.time()
output = subprocess.check_output(['xcrun', 'simctl', 'launch', device, bundle] + sys.argv[2:], text=True)
pid = int(output.rsplit(':', 1)[1])
root = pathlib.Path(subprocess.check_output(['xcrun', 'simctl', 'get_app_container', device, bundle, 'data'], text=True).strip())
for _ in range(200):
    marker = root / 'Documents/ready.txt'
    if marker.exists() and marker.stat().st_mtime >= started:
        break
    time.sleep(.1)
else:
    raise RuntimeError('Fresh registration marker missing; reinstall the test app')
os.kill(pid, signal.SIGSTOP)
try:
    time.sleep(12)
    with urllib.request.urlopen('http://127.0.0.1:18744/details', timeout=3) as response:
        counts = json.load(response)
    assert counts['finished'].get('/slow-one') == 1, counts
    assert counts['finished'].get('/slow-one-b') == 1, counts
    assert counts['finished'].get('/slow-two') == 1, counts
    assert counts['started'].get('/cached', 0) == 0, counts
    print('Both chapters transferred while the app process was stopped:', counts, flush=True)
finally:
    os.kill(pid, signal.SIGCONT)
for _ in range(200):
    result = root / 'Documents/result.txt'
    if result.exists():
        assert result.read_text() == 'passed', result.read_text()
        with zipfile.ZipFile(root / 'Documents/one.cbz') as archive:
            assert sorted(archive.namelist()) == ['0001.png', '0002.png', '0003.png', 'ComicInfo.xml']
            assert archive.testzip() is None
        print('PASS: resumed archive includes cached pages; generation and HTTP 403 survive native state', flush=True)
        break
    time.sleep(.1)
else:
    raise RuntimeError('Files did not finalize after resume')
