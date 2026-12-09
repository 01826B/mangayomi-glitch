#!/bin/sh
set -eu
adb shell mkdir -p /data/local/tmp/ocr/model /data/local/tmp/ocr/npu
for f in nova_prefill.onnx nova_decode.onnx det.onnx config.json vocab.json pos_embedding.bin; do adb push "$1/$f" /data/local/tmp/ocr/model/; done
adb push "$2" /data/local/tmp/ocr/npu/libonnxruntime.so
adb shell chmod -R a+rX /data/local/tmp/ocr
cd "$(dirname "$0")/../android"
if [ "${3:-}" = "--emulator" ]; then
  ./gradlew :app:connectedGlitchDebugAndroidTest -Pandroid.testInstrumentationRunnerArguments.class=com.kodjodevf.mangayomi.PageOcrGlitchTest#sessionsOpenWithTheAppOptions -Pandroid.testInstrumentationRunnerArguments.prepack=false
else
  ./gradlew :app:connectedGlitchDebugAndroidTest -Pandroid.testInstrumentationRunnerArguments.class=com.kodjodevf.mangayomi.PageOcrGlitchTest
fi
