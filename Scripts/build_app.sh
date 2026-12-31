#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="PanelFlow"
APP_BUNDLE="${ROOT_DIR}/${APP_NAME}.app"
CONTENTS_DIR="${APP_BUNDLE}/Contents"
MACOS_DIR="${CONTENTS_DIR}/MacOS"
RESOURCES_DIR="${CONTENTS_DIR}/Resources"

echo "==> Building ${APP_NAME} (release, Universal: arm64 + x86_64)..."
cd "${ROOT_DIR}"
swift build -c release --arch arm64 --arch x86_64 --disable-sandbox

BIN_PATH="${ROOT_DIR}/.build/apple/Products/Release/${APP_NAME}"
if [[ ! -f "${BIN_PATH}" ]]; then
    echo "Universal release binary not found at ${BIN_PATH}" >&2
    exit 1
fi
echo "==> Architectures: $(lipo -archs "${BIN_PATH}")"

echo "==> Assembling ${APP_BUNDLE}..."
rm -rf "${APP_BUNDLE}"
mkdir -p "${MACOS_DIR}" "${RESOURCES_DIR}"

cp "${BIN_PATH}" "${MACOS_DIR}/${APP_NAME}"
chmod +x "${MACOS_DIR}/${APP_NAME}"

# Generate native multi-resolution macOS .icns icon
swift "${ROOT_DIR}/Scripts/generate_icon.swift" "${RESOURCES_DIR}/AppIcon.icns"

# Bundle compiled Core ML RF-DETR panel detector model + required NOTICE
MODEL_COMPILED="${ROOT_DIR}/Resources/Models/manga-panel-rfdetr-med-576-fp16.mlmodelc"
MODEL_PACKAGE="${ROOT_DIR}/Resources/Models/manga-panel-rfdetr-med-576-fp16.mlpackage"
if [[ ! -d "${MODEL_COMPILED}" && -d "${MODEL_PACKAGE}" ]]; then
    echo "==> Compiling Core ML panel detector..."
    xcrun coremlcompiler compile "${MODEL_PACKAGE}" "${ROOT_DIR}/Resources/Models"
fi
if [[ -d "${MODEL_COMPILED}" ]]; then
    echo "==> Bundling Core ML panel detector..."
    cp -R "${MODEL_COMPILED}" "${RESOURCES_DIR}/"
    cp "${ROOT_DIR}/Resources/Models/NOTICE" "${RESOURCES_DIR}/NOTICE"
fi

cat > "${CONTENTS_DIR}/Info.plist" << 'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleExecutable</key>
    <string>PanelFlow</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>com.panelflow.comicreader</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>PanelFlow</string>
    <key>CFBundleDisplayName</key>
    <string>PanelFlow</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>1.0.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>LSApplicationCategoryType</key>
    <string>public.app-category.entertainment</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSSupportsAutomaticGraphicsSwitching</key>
    <true/>
    <key>CFBundleDocumentTypes</key>
    <array>
        <dict>
            <key>CFBundleTypeName</key>
            <string>Comic Book ZIP Archive</string>
            <key>CFBundleTypeRole</key>
            <string>Viewer</string>
            <key>LSHandlerRank</key>
            <string>Alternate</string>
            <key>LSItemContentTypes</key>
            <array>
                <string>com.panelflow.cbz</string>
                <string>public.zip-archive</string>
            </array>
            <key>CFBundleTypeExtensions</key>
            <array>
                <string>cbz</string>
                <string>CBZ</string>
            </array>
        </dict>
        <dict>
            <key>CFBundleTypeName</key>
            <string>Comic Book RAR Archive</string>
            <key>CFBundleTypeRole</key>
            <string>Viewer</string>
            <key>LSHandlerRank</key>
            <string>Alternate</string>
            <key>LSItemContentTypes</key>
            <array>
                <string>com.panelflow.cbr</string>
            </array>
            <key>CFBundleTypeExtensions</key>
            <array>
                <string>cbr</string>
                <string>CBR</string>
                <string>rar</string>
                <string>cb7</string>
            </array>
        </dict>
    </array>
    <key>UTImportedTypeDeclarations</key>
    <array>
        <dict>
            <key>UTTypeIdentifier</key>
            <string>com.panelflow.cbz</string>
            <key>UTTypeDescription</key>
            <string>Comic Book ZIP Archive</string>
            <key>UTTypeConformsTo</key>
            <array>
                <string>public.zip-archive</string>
            </array>
            <key>UTTypeTagSpecification</key>
            <dict>
                <key>public.filename-extension</key>
                <array>
                    <string>cbz</string>
                </array>
            </dict>
        </dict>
        <dict>
            <key>UTTypeIdentifier</key>
            <string>com.panelflow.cbr</string>
            <key>UTTypeDescription</key>
            <string>Comic Book RAR Archive</string>
            <key>UTTypeConformsTo</key>
            <array>
                <string>public.archive</string>
            </array>
            <key>UTTypeTagSpecification</key>
            <dict>
                <key>public.filename-extension</key>
                <array>
                    <string>cbr</string>
                </array>
            </dict>
        </dict>
    </array>
</dict>
</plist>
EOF

echo "==> Ad-hoc signing ${APP_BUNDLE}..."
codesign --force --deep --sign - "${APP_BUNDLE}"

APP_SIZE="$(du -sh "${APP_BUNDLE}" | awk '{print $1}')"
echo "==> Done! Built ${APP_BUNDLE} (${APP_SIZE})"
