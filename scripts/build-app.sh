#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

CONFIG="debug"
APP_NAME="NotchPanel"
BUNDLE_ID="com.xtbreak.notchpanel"
DEFAULT_SIGN_IDENTITY="NotchPanel Local Code Signing"
SIGN_IDENTITY="${NOTCH_PANEL_SIGN_IDENTITY:-}"
PREVIOUS_APP="${NOTCH_PANEL_PREVIOUS_APP:-}"

while [[ $# -gt 0 ]]; do
  case "$1" in
    --release)
      CONFIG="release"
      shift
      ;;
    --debug)
      CONFIG="debug"
      shift
      ;;
    --sign-identity)
      SIGN_IDENTITY="${2:-}"
      shift 2
      ;;
    *)
      echo "未知参数: $1" >&2
      exit 2
      ;;
  esac
done

echo "==> 编译 NotchPanelApp ($CONFIG)"
swift build -c "$CONFIG" --product NotchPanelApp

BIN_PATH="$(swift build -c "$CONFIG" --show-bin-path)/NotchPanelApp"
if [[ ! -x "$BIN_PATH" ]]; then
  echo "FAIL: 未找到编译产物 $BIN_PATH" >&2
  exit 1
fi

APP_BUNDLE="$ROOT_DIR/build/${APP_NAME}.app"
CONTENTS_DIR="$APP_BUNDLE/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"

rm -rf "$APP_BUNDLE"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"

cp "$BIN_PATH" "$MACOS_DIR/$APP_NAME"
chmod +x "$MACOS_DIR/$APP_NAME"
cp Resources/Icons/{NotchPanel.icns,NotchPanelTemplate.png,NotchPanelTemplate@2x.png} "$RESOURCES_DIR/"

cat > "$CONTENTS_DIR/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key>
  <string>zh_CN</string>
  <key>CFBundleDisplayName</key>
  <string>${APP_NAME}</string>
  <key>CFBundleExecutable</key>
  <string>${APP_NAME}</string>
  <key>CFBundleIconFile</key>
  <string>NotchPanel.icns</string>
  <key>CFBundleIdentifier</key>
  <string>${BUNDLE_ID}</string>
  <key>CFBundleInfoDictionaryVersion</key>
  <string>6.0</string>
  <key>CFBundleName</key>
  <string>${APP_NAME}</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>CFBundleShortVersionString</key>
  <string>0.1.0</string>
  <key>CFBundleVersion</key>
  <string>1</string>
  <key>LSMinimumSystemVersion</key>
  <string>14.2</string>
  <key>LSUIElement</key>
  <true/>
  <key>NSHighResolutionCapable</key>
  <true/>
  <key>NSMicrophoneUsageDescription</key>
  <string>NotchPanel 需要访问麦克风以进行后台与双音源录音。</string>
  <key>NSAudioCaptureUsageDescription</key>
  <string>NotchPanel 需要采集系统音频以实现双音源清晰录音且不压低播放音量。</string>
</dict>
</plist>
EOF

# 选择本机固定自签证书（若存在），否则回退 ad-hoc 签名
if [[ -z "$SIGN_IDENTITY" ]]; then
  FOUND_HASH=$(security find-identity -p codesigning 2>/dev/null | grep "\"${DEFAULT_SIGN_IDENTITY}\"" | head -n 1 | awk '{print $2}' || true)
  if [[ -n "$FOUND_HASH" ]]; then
    SIGN_IDENTITY="$FOUND_HASH"
  else
    SIGN_IDENTITY="-"
  fi
fi

echo "==> 代码签名 ($SIGN_IDENTITY)"
codesign --force --deep --sign "$SIGN_IDENTITY" --identifier "$BUNDLE_ID" "$APP_BUNDLE"
codesign --verify --deep --strict "$APP_BUNDLE"

if [[ -n "$PREVIOUS_APP" && -d "$PREVIOUS_APP" && "$SIGN_IDENTITY" != "-" ]]; then
  echo "==> 校验与上一版签名身份连续性"
  PREV_REQ=$(codesign -d -r- "$PREVIOUS_APP" 2>&1 | sed -n 's/^designated => //p')
  CURR_REQ=$(codesign -d -r- "$APP_BUNDLE" 2>&1 | sed -n 's/^designated => //p')
  if [[ -n "$PREV_REQ" && -n "$CURR_REQ" ]]; then
    codesign --verify --strict -R "=$PREV_REQ" "$APP_BUNDLE"
    codesign --verify --strict -R "=$CURR_REQ" "$PREVIOUS_APP"
  fi
fi

echo "OK: 构建完成 -> $APP_BUNDLE (大小: $(du -sh "$APP_BUNDLE" | awk '{print $1}'))"
echo "提示：开发构建仅产出在项目目录内，不会改动 /Applications 或开机自启。"
