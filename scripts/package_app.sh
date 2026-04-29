#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="Graphite Scholar"
BUNDLE_ID="local.graphite-scholar.app"
BUILD_DIR="$ROOT_DIR/.build/release"
DIST_DIR="$ROOT_DIR/dist"
APP_DIR="$DIST_DIR/$APP_NAME.app"
CONTENTS_DIR="$APP_DIR/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"
ICON_FILE="GraphiteScholar.icns"
DOCLAYOUT_MODEL="$ROOT_DIR/Models/doclayout_yolo_docstructbench_imgsz1024.pt"
DOCLAYOUT_VENV="$ROOT_DIR/.venv-doclayout"

cd "$ROOT_DIR"
swift build -c release
swift "$ROOT_DIR/scripts/make_app_icon.swift" "$DIST_DIR/$ICON_FILE"

rm -rf "$APP_DIR"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR/Scripts" "$RESOURCES_DIR/Models"
cp "$BUILD_DIR/GraphiteScholar" "$MACOS_DIR/$APP_NAME"
cp "$ROOT_DIR/scripts/publaynet_layout.py" "$RESOURCES_DIR/Scripts/publaynet_layout.py"
cp "$ROOT_DIR/scripts/layout_detect_doclayout.py" "$RESOURCES_DIR/Scripts/layout_detect_doclayout.py"
cp "$ROOT_DIR/scripts/pdf_extract_pdffigures2.py" "$RESOURCES_DIR/Scripts/pdf_extract_pdffigures2.py"
cp "$ROOT_DIR/scripts/ppstructure_table.py" "$RESOURCES_DIR/Scripts/ppstructure_table.py"
cp "$DIST_DIR/$ICON_FILE" "$RESOURCES_DIR/$ICON_FILE"

if [[ -f "$DOCLAYOUT_MODEL" ]]; then
    cp "$DOCLAYOUT_MODEL" "$RESOURCES_DIR/Models/doclayout_yolo_docstructbench_imgsz1024.pt"
else
    echo "Warning: DocLayout-YOLO model not found at $DOCLAYOUT_MODEL" >&2
    echo "         The packaged app will fall back unless GRAPHITE_DOCLAYOUT_MODEL is set." >&2
fi

if [[ -x "$DOCLAYOUT_VENV/bin/python" ]]; then
    echo "Copying DocLayout Python environment into app bundle..."
    rm -rf "$RESOURCES_DIR/PythonEnv"
    ditto "$DOCLAYOUT_VENV" "$RESOURCES_DIR/PythonEnv"
    BUNDLED_PYTHON3="$RESOURCES_DIR/PythonEnv/bin/python3"
    if [[ -L "$BUNDLED_PYTHON3" ]]; then
        PYTHON_TARGET="$(readlink "$BUNDLED_PYTHON3")"
        if [[ "$PYTHON_TARGET" = /* && -x "$PYTHON_TARGET" ]]; then
            rm "$BUNDLED_PYTHON3"
            cp "$PYTHON_TARGET" "$BUNDLED_PYTHON3"
            chmod +x "$BUNDLED_PYTHON3"
        fi
    fi
else
    echo "Warning: DocLayout Python environment not found at $DOCLAYOUT_VENV" >&2
    echo "         Create it with: python3 -m venv .venv-doclayout && .venv-doclayout/bin/python -m pip install doclayout-yolo huggingface_hub opencv-python" >&2
fi

cat > "$CONTENTS_DIR/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN"
 "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key>
    <string>$APP_NAME</string>
    <key>CFBundleIdentifier</key>
    <string>$BUNDLE_ID</string>
    <key>CFBundleName</key>
    <string>$APP_NAME</string>
    <key>CFBundleDisplayName</key>
    <string>$APP_NAME</string>
    <key>CFBundleIconFile</key>
    <string>$ICON_FILE</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>0.1.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSMinimumSystemVersion</key>
    <string>13.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
</dict>
</plist>
PLIST

echo "Created $APP_DIR"
