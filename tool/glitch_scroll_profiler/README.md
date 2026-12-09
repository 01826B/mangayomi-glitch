# Scroll profiler (GLITCH tooling)

Measures library-screen scrolling on a real device: raster/UI frame durations
from the Dart timeline plus the UI isolate's CPU samples, so a regression shows
up as numbers instead of a feeling. Used to find the blurred-title-shadow
raster cost in issue #1.

```bash
# 1. profile build, installed on the device
flutter build apk --flavor glitch --profile --target-platform android-arm64 --split-per-abi
adb -s <serial> install -r build/app/outputs/flutter-apk/app-arm64-v8a-glitch-profile.apk

# 2. launch with the Dart profiler on, grab the VM service URL from logcat
adb -s <serial> shell am start -n com.kodjodevf.mangayomi.glitch/com.kodjodevf.mangayomi.MainActivity \
  --ez enable-dart-profiling true --ez endless-trace-buffer true
adb -s <serial> logcat -d | grep -o 'Dart VM service is listening on http://[^ ]*'
adb -s <serial> forward tcp:<port> tcp:<port>

# 3. run (13 flings: 3 away from the top, then alternating so pull-to-refresh never fires)
cd tool/glitch_scroll_profiler && dart pub get
dart run bin/scroll_profiler.dart 'ws://127.0.0.1:<port>/<token>/ws' <serial> 13
```

Read `GPURasterizer::Draw` (raster) and `Frame` (UI) rows; at 120 Hz the budget
is 8.3 ms, so count frames over 12 ms. Run it two or three times — the device's
thermal/power state moves the numbers between runs. Keep the screen unlocked
and no library update running unless that is what you want to measure.

## Recording a user-driven session

With `0` swipes the script only records for the given number of seconds while
you drive the screen yourself (reader page turns, a manual sync, ...), and an
optional fifth argument dumps every completed event as JSON lines for offline
analysis. It also prints a vsync-to-vsync gap histogram: frames that were never
scheduled (the UI isolate busy outside the frame pipeline) show up there even
when every rendered frame is fast.

```bash
dart run bin/scroll_profiler.dart 'ws://127.0.0.1:<port>/<token>/ws' <serial> 0 30 /tmp/timeline.jsonl
```

The app must have been started with `--ez enable-dart-profiling true` for the
CPU samples; a relaunch from the launcher loses the flag.
