import os
import pathlib
import subprocess
import sys
import time

device = os.environ.get("GLITCH_TEST_SIMULATOR", "booted")
bundle = sys.argv[1]
extra = sys.argv[2:]
root = pathlib.Path(subprocess.check_output(['xcrun', 'simctl', 'get_app_container', device, bundle, 'data'], text=True).strip())
for name in ('seeded.txt', 'result.txt'):
    path = root / 'Documents' / name
    if path.exists():
        path.unlink()
started = time.time()
subprocess.check_output(['xcrun', 'simctl', 'launch', device, bundle, '--seed'] + extra, text=True)
seeded = root / 'Documents/seeded.txt'
while not seeded.exists():
    if time.time() - started > 180:
        raise RuntimeError('Seed did not finish registering')
    time.sleep(.2)
print('seed:', seeded.read_text(), flush=True)
subprocess.run(['xcrun', 'simctl', 'terminate', device, bundle], check=False)
time.sleep(1)
subprocess.check_output(['xcrun', 'simctl', 'launch', device, bundle] + extra, text=True)
result = root / 'Documents/result.txt'
started = time.time()
while not result.exists():
    if time.time() - started > 1800:
        import urllib.request, json
        with urllib.request.urlopen('http://127.0.0.1:18744/stats', timeout=3) as response:
            stats = json.load(response)
        pages = {k: v for k, v in stats.items() if k.startswith('/w-')}
        print('server: requested', len(pages), 'pages; duplicates', sum(1 for v in pages.values() if v > 1), flush=True)
        raise RuntimeError('No result after relaunch')
    time.sleep(.5)
text = result.read_text()
print('relaunch:', text, flush=True)
assert text.startswith('passed'), text
