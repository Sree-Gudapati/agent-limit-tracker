#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
cd "$REPO_ROOT"

PRODUCT_NAME="GaugeApp"
APP_BUNDLE="Gauge.app"
PLIST_SOURCE="Resources/Info.plist"

if [[ ! -f "$PLIST_SOURCE" ]]; then
    echo "error: missing $PLIST_SOURCE" >&2
    exit 1
fi

echo "Building $PRODUCT_NAME (release)..."
swift build -c release

BIN_DIR="$(swift build -c release --show-bin-path)"
BINARY_PATH="$BIN_DIR/$PRODUCT_NAME"

if [[ ! -x "$BINARY_PATH" ]]; then
    echo "error: expected built binary at $BINARY_PATH" >&2
    exit 1
fi

echo "Assembling $APP_BUNDLE..."
rm -rf "$APP_BUNDLE"
mkdir -p "$APP_BUNDLE/Contents/MacOS" "$APP_BUNDLE/Contents/Resources"

cp "$BINARY_PATH" "$APP_BUNDLE/Contents/MacOS/$PRODUCT_NAME"
chmod +x "$APP_BUNDLE/Contents/MacOS/$PRODUCT_NAME"
cp "$PLIST_SOURCE" "$APP_BUNDLE/Contents/Info.plist"
cp Sources/GaugeApp/{OpenAIBlossom.png,ClaudeCode.png,Antigravity.png,LobeIcons-LICENSE.txt} "$APP_BUNDLE/Contents/Resources/"
cp Sources/GaugeApp/{robot-excited.svg,MaterialDesign-LICENSE.txt} "$APP_BUNDLE/Contents/Resources/"
cp Sources/GaugeApp/{OpenCode,Cursor,Copilot,Gemini,Aider,Goose,Amp,Qwen}.png "$APP_BUNDLE/Contents/Resources/"
cp Sources/GaugeApp/{Muse,Grok,Crush,Pi,Hermes,OpenClaw,OpenHands,Cline,Kilo,Kimi,Kiro,Vibe,DeepSeek,Factory,OMP}.png "$APP_BUNDLE/Contents/Resources/"

echo "Ad-hoc signing $APP_BUNDLE..."
codesign --force --deep --sign - "$APP_BUNDLE"

echo "Done: $REPO_ROOT/$APP_BUNDLE"
