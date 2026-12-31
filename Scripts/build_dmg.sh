#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_BUNDLE="${ROOT_DIR}/PanelFlow.app"
OUT_DMG="${ROOT_DIR}/PanelFlow.dmg"
STAGE_DIR="${ROOT_DIR}/.build/dmg_stage"

if [[ ! -d "${APP_BUNDLE}" ]]; then
    echo "PanelFlow.app not found; building first..."
    "${ROOT_DIR}/Scripts/build_app.sh"
fi

echo "==> Packaging ${OUT_DMG}..."
rm -rf "${STAGE_DIR}" "${OUT_DMG}"
mkdir -p "${STAGE_DIR}"

cp -R "${APP_BUNDLE}" "${STAGE_DIR}/PanelFlow.app"
ln -s /Applications "${STAGE_DIR}/Applications"

/usr/bin/hdiutil create \
    -volname "PanelFlow" \
    -srcfolder "${STAGE_DIR}" \
    -ov \
    -format UDZO \
    "${OUT_DMG}" >/dev/null

rm -rf "${STAGE_DIR}"
DMG_SIZE="$(du -sh "${OUT_DMG}" | awk '{print $1}')"
echo "==> Done! Built ${OUT_DMG} (${DMG_SIZE})"
