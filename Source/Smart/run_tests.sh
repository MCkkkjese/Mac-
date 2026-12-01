#!/bin/sh
# 編譯並執行判斷器單元測試
set -e
cd "$(dirname "$0")"
OUT="${TMPDIR:-/tmp}/smart_detector_test"
clang++ -std=c++17 -I. -I../Engine/Mandarin SmartDetectorTest.cpp ../Engine/Mandarin/Mandarin.cpp -o "$OUT"
"$OUT"
