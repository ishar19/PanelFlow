#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
ANDROID_DIR="${ROOT_DIR}/Android/PanelFlowAndroid"
BUILD_DIR="${ROOT_DIR}/.build/android"
OUT_APK="${ROOT_DIR}/PanelFlow.apk"
KEYSTORE="${ROOT_DIR}/Android/panelflow-signing.keystore"

JAVA_HOME="${JAVA_HOME:-/opt/homebrew/opt/openjdk@17/libexec/openjdk.jdk/Contents/Home}"
if [[ ! -d "${JAVA_HOME}" ]]; then
    JAVA_HOME="/opt/homebrew/opt/openjdk@17"
fi
export JAVA_HOME
export PATH="${JAVA_HOME}/bin:${PATH}"

ANDROID_SDK="${ANDROID_HOME:-$HOME/Library/Android/sdk}"
BUILD_TOOLS="$(ls -d "${ANDROID_SDK}/build-tools/"* | sort -V | tail -n 1)"
PLATFORM_JAR="$(ls "${ANDROID_SDK}/platforms/"*/android.jar | sort -V | tail -n 1)"

echo "==> Building PanelFlow Android APK..."
echo "    JDK: ${JAVA_HOME}"
echo "    Build Tools: ${BUILD_TOOLS}"
echo "    Platform: ${PLATFORM_JAR}"

rm -rf "${BUILD_DIR}"
mkdir -p "${BUILD_DIR}/res_compiled" "${BUILD_DIR}/gen" "${BUILD_DIR}/classes" "${BUILD_DIR}/dex"

# 1. Compile Android resources
"${BUILD_TOOLS}/aapt2" compile --dir "${ANDROID_DIR}/res" -o "${BUILD_DIR}/res_compiled/res.zip"

# 2. Link manifest + resources & generate R.java
"${BUILD_TOOLS}/aapt2" link \
    -o "${BUILD_DIR}/unaligned.apk" \
    -I "${PLATFORM_JAR}" \
    --manifest "${ANDROID_DIR}/AndroidManifest.xml" \
    --min-sdk-version 26 \
    --target-sdk-version 35 \
    --java "${BUILD_DIR}/gen" \
    "${BUILD_DIR}/res_compiled/res.zip"

# 3. Compile Java sources
find "${ANDROID_DIR}/src" "${BUILD_DIR}/gen" -name "*.java" > "${BUILD_DIR}/sources.txt"
"${JAVA_HOME}/bin/javac" \
    --release 11 \
    -classpath "${PLATFORM_JAR}" \
    -d "${BUILD_DIR}/classes" \
    @"${BUILD_DIR}/sources.txt"

# 4. Dex classes with D8
find "${BUILD_DIR}/classes" -name "*.class" > "${BUILD_DIR}/classes.txt"
"${BUILD_TOOLS}/d8" \
    --min-api 26 \
    --lib "${PLATFORM_JAR}" \
    --output "${BUILD_DIR}/dex" \
    @"${BUILD_DIR}/classes.txt"

# 5. Add classes.dex into APK
(cd "${BUILD_DIR}/dex" && /usr/bin/zip -q -u "${BUILD_DIR}/unaligned.apk" classes.dex)

# 6. Align APK
"${BUILD_TOOLS}/zipalign" -f -p 4 "${BUILD_DIR}/unaligned.apk" "${BUILD_DIR}/aligned.apk"

# 7. Sign APK (generate persistent local keystore if needed)
if [[ ! -f "${KEYSTORE}" ]]; then
    echo "==> Generating Android signing keystore..."
    "${JAVA_HOME}/bin/keytool" -genkeypair \
        -keystore "${KEYSTORE}" \
        -storepass panelflow123 \
        -keypass panelflow123 \
        -alias panelflow \
        -keyalg RSA \
        -keysize 2048 \
        -validity 10000 \
        -dname "CN=PanelFlow, OU=Mobile, O=PanelFlow, L=Local, S=CA, C=US" >/dev/null 2>&1
fi

"${BUILD_TOOLS}/apksigner" sign \
    --ks "${KEYSTORE}" \
    --ks-key-alias panelflow \
    --ks-pass pass:panelflow123 \
    --key-pass pass:panelflow123 \
    --out "${OUT_APK}" \
    "${BUILD_DIR}/aligned.apk"

"${BUILD_TOOLS}/apksigner" verify --verbose "${OUT_APK}" >/dev/null

APK_SIZE="$(du -sh "${OUT_APK}" | awk '{print $1}')"
echo "==> Done! Built & signed ${OUT_APK} (${APK_SIZE})"
