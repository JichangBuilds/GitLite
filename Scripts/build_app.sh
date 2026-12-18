#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="GitLite"
APP_VERSION="${APP_VERSION:-1.0.0}"
MIN_MACOS="${MIN_MACOS:-14.0}"
BUILD_ARCH="${BUILD_ARCH:-universal}" # universal | arm64 | x86_64 | native
APP_BUNDLE="${ROOT_DIR}/${APP_NAME}.app"
BUILD_DIR="${ROOT_DIR}/.build"
ICONSET_DIR="${BUILD_DIR}/AppIcon.iconset"
ICNS_FILE="${BUILD_DIR}/AppIcon.icns"

cd "${ROOT_DIR}"

echo "==> 1/5 编译 Release 二进制 (模式: ${BUILD_ARCH}, macOS ${MIN_MACOS}+)..."
case "${BUILD_ARCH}" in
  universal)
    echo "   -> [1/2] 编译 Apple Silicon (arm64-apple-macosx${MIN_MACOS})..."
    swift build -c release --triple "arm64-apple-macosx${MIN_MACOS}"
    ARM64_BIN="$(swift build -c release --triple "arm64-apple-macosx${MIN_MACOS}" --show-bin-path)/${APP_NAME}"

    echo "   -> [2/2] 编译 Intel (x86_64-apple-macosx${MIN_MACOS})..."
    swift build -c release --triple "x86_64-apple-macosx${MIN_MACOS}"
    X86_BIN="$(swift build -c release --triple "x86_64-apple-macosx${MIN_MACOS}" --show-bin-path)/${APP_NAME}"

    UNIVERSAL_DIR="${BUILD_DIR}/universal/release"
    mkdir -p "${UNIVERSAL_DIR}"
    BIN_PATH="${UNIVERSAL_DIR}/${APP_NAME}"
    echo "   -> 使用 lipo 合并为通用二进制 (Universal Binary)..."
    lipo -create "${ARM64_BIN}" "${X86_BIN}" -output "${BIN_PATH}"
    ;;
  arm64)
    swift build -c release --triple "arm64-apple-macosx${MIN_MACOS}"
    BIN_PATH="$(swift build -c release --triple "arm64-apple-macosx${MIN_MACOS}" --show-bin-path)/${APP_NAME}"
    ;;
  x86_64)
    swift build -c release --triple "x86_64-apple-macosx${MIN_MACOS}"
    BIN_PATH="$(swift build -c release --triple "x86_64-apple-macosx${MIN_MACOS}" --show-bin-path)/${APP_NAME}"
    ;;
  native)
    swift build -c release
    BIN_PATH="$(swift build -c release --show-bin-path)/${APP_NAME}"
    ;;
  *)
    echo "ERROR: 不支持的 BUILD_ARCH=${BUILD_ARCH}（可选: universal | arm64 | x86_64 | native）" >&2
    exit 1
    ;;
esac

if [[ ! -x "${BIN_PATH}" ]]; then
  echo "ERROR: Release binary not found at ${BIN_PATH}" >&2
  exit 1
fi

echo "==> 检查二进制架构:"
lipo -info "${BIN_PATH}"
file "${BIN_PATH}"

echo "==> 2/5 生成原生 macOS AppIcon.icns..."
rm -rf "${ICONSET_DIR}" "${ICNS_FILE}"
swift "${ROOT_DIR}/Scripts/generate_icon.swift" "${ICONSET_DIR}"
iconutil -c icns "${ICONSET_DIR}" -o "${ICNS_FILE}"

echo "==> 3/5 组装 ${APP_NAME}.app 应用包..."
rm -rf "${APP_BUNDLE}"
mkdir -p "${APP_BUNDLE}/Contents/MacOS"
mkdir -p "${APP_BUNDLE}/Contents/Resources"

cp "${BIN_PATH}" "${APP_BUNDLE}/Contents/MacOS/${APP_NAME}"
chmod +x "${APP_BUNDLE}/Contents/MacOS/${APP_NAME}"
cp "${ICNS_FILE}" "${APP_BUNDLE}/Contents/Resources/AppIcon.icns"
printf "APPL????" > "${APP_BUNDLE}/Contents/PkgInfo"

cat > "${APP_BUNDLE}/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>zh_CN</string>
    <key>CFBundleDisplayName</key>
    <string>GitLite</string>
    <key>CFBundleExecutable</key>
    <string>GitLite</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>com.gitlite.macos</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>GitLite</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>${APP_VERSION}</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSApplicationCategoryType</key>
    <string>public.app-category.developer-tools</string>
    <key>LSMinimumSystemVersion</key>
    <string>${MIN_MACOS}</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSPrincipalClass</key>
    <string>NSApplication</string>
    <key>NSSupportsAutomaticGraphicsSwitching</key>
    <true/>
</dict>
</plist>
EOF

echo "==> 4/5 Ad-hoc 代码签名与校验 (同时签名全部架构切片)..."
codesign --force --deep --sign - "${APP_BUNDLE}"
codesign --verify --deep --strict --verbose=2 "${APP_BUNDLE}"

echo "==> 5/5 打包完成！"
du -sh "${APP_BUNDLE}"
echo "应用路径: ${APP_BUNDLE}"
