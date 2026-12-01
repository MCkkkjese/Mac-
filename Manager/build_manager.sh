#!/bin/sh
# 編譯輸入法本體 + 「智慧注音」管理工具，並把工具放進 /Applications。
# 用法：Manager/build_manager.sh            （編譯並放到 /Applications）
#       Manager/build_manager.sh --no-copy  （只編譯，產物在 ~/Library/Caches/SmartZhuyin/Manager/）
set -e
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
# 編譯暫存放在「快取」資料夾，不放在專案裡（專案在桌面，會被 iCloud 同步）
CACHE="$HOME/Library/Caches/SmartZhuyin"
mkdir -p "$CACHE"

echo "▶ 編譯輸入法本體…"
xcodebuild -project McBopomofo.xcodeproj -scheme McBopomofo -configuration Release \
  -derivedDataPath "$CACHE/build" CODE_SIGN_IDENTITY="-" build > "$CACHE/build.log" 2>&1 \
  || { grep -E "error:" "$CACHE/build.log" | head; echo "編譯失敗，詳見 $CACHE/build.log"; exit 1; }
IME="$CACHE/build/Build/Products/Release/McBopomofo.app"

OUT="$CACHE/Manager/智慧注音.app"
echo "▶ 組裝管理工具 $OUT"
rm -rf "$OUT"
mkdir -p "$OUT/Contents/MacOS" "$OUT/Contents/Resources"
swiftc -O -parse-as-library -target "$(uname -m)-apple-macos13.0" Source/Smart/SmartSync.swift \
  Manager/SmartZhuyinManager.swift -o "$OUT/Contents/MacOS/SmartZhuyinManager"
cp "$IME/Contents/Resources/AppIcon.icns" "$OUT/Contents/Resources/AppIcon.icns"
# 輸入法本體放在工具裡，安裝時複製出去（改名為 SmartZhuyin.app）
cp -R "$IME" "$OUT/Contents/Resources/SmartZhuyin.app"
VERSION=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" "$IME/Contents/Info.plist")
cat > "$OUT/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>org.smartzhuyin.manager</string>
  <key>CFBundleName</key><string>智慧注音</string>
  <key>CFBundleDisplayName</key><string>智慧注音</string>
  <key>CFBundleExecutable</key><string>SmartZhuyinManager</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$(date +%Y%m%d%H%M)</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST
codesign --force --deep --sign - "$OUT" >/dev/null 2>&1
echo "✔ 完成：$OUT"

if [ "$1" != "--no-copy" ]; then
  rm -rf "/Applications/智慧注音.app"
  cp -R "$OUT" "/Applications/智慧注音.app"
  echo "✔ 已放到 /Applications/智慧注音.app"
fi
