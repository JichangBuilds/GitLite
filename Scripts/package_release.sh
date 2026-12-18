#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="GitLite"
APP_VERSION="${APP_VERSION:-1.3.0}"
DIST_DIR="${ROOT_DIR}/dist"
APP_BUNDLE="${ROOT_DIR}/${APP_NAME}.app"
DMG_PATH="${DIST_DIR}/${APP_NAME}-${APP_VERSION}-Universal.dmg"
SRC_ZIP_PATH="${DIST_DIR}/${APP_NAME}-${APP_VERSION}-Source.zip"

cd "${ROOT_DIR}"
mkdir -p "${DIST_DIR}"

echo "=========================================="
echo "步骤 1/3：构建 Universal (arm64 + x86_64) 应用包"
echo "=========================================="
BUILD_ARCH="universal" APP_VERSION="${APP_VERSION}" "${ROOT_DIR}/Scripts/build_app.sh"

echo "=========================================="
echo "步骤 2/3：制作 macOS DMG 图形安装包"
echo "=========================================="
DMG_STAGE="$(mktemp -d /tmp/gitlite-dmg-stage.XXXXXX)"
trap 'rm -rf "${DMG_STAGE}"' EXIT

cp -R "${APP_BUNDLE}" "${DMG_STAGE}/${APP_NAME}.app"
ln -s /Applications "${DMG_STAGE}/Applications"

cat > "${DMG_STAGE}/首次安装说明.txt" <<'EOF'
GitLite macOS 轻量原生 Git 管理工具（Apple Silicon M 系列 + Intel 通用版）
========================================================================

【安装步骤】
1. 将左侧的 GitLite.app 拖拽到右侧的 Applications（应用程序）文件夹中。
2. 弹出镜像后，从“应用程序”或启动台打开 GitLite。

【跨设备传输后首次打开提示“已损坏”或“无法验证开发者”怎么办？】
本安装包为本地自签名（Ad-hoc）版本，未经过 Apple 付费开发者公证。
通过隔空投送（AirDrop）、微信、网盘或 U 盘复制到另一台 M 系列 Mac 时，
macOS 会自动为文件加上隔离属性（com.apple.quarantine），导致首次打开被拦截。

只需在“应用程序”拖入完成后，打开终端执行以下一行命令清除隔离标记即可正常使用：

    xattr -cr /Applications/GitLite.app

【系统要求】
- macOS 14.0 (Sonoma) 及以上
- 原生支持 Apple Silicon (M1 / M2 / M3 / M4) 与 Intel (x86_64)
- 系统已安装 git（Xcode Command Line Tools 或 Homebrew git 均可）
EOF

rm -f "${DMG_PATH}"
hdiutil create \
  -volname "${APP_NAME} ${APP_VERSION}" \
  -srcfolder "${DMG_STAGE}" \
  -ov \
  -format UDZO \
  -imagekey zlib-level=9 \
  "${DMG_PATH}"

echo "==> 校验 DMG 镜像完整性..."
hdiutil verify "${DMG_PATH}"

echo "=========================================="
echo "步骤 3/3：打包干净的完整源码归档"
echo "=========================================="
SRC_STAGE="$(mktemp -d /tmp/gitlite-src-stage.XXXXXX)"
SRC_ROOT="${SRC_STAGE}/${APP_NAME}-${APP_VERSION}-Source"
mkdir -p "${SRC_ROOT}"

cp "${ROOT_DIR}/Package.swift" "${SRC_ROOT}/"
cp "${ROOT_DIR}/README.md" "${SRC_ROOT}/"
cp "${ROOT_DIR}/LICENSE" "${SRC_ROOT}/"
cp "${ROOT_DIR}/.gitignore" "${SRC_ROOT}/"
cp -R "${ROOT_DIR}/Sources" "${SRC_ROOT}/"
cp -R "${ROOT_DIR}/Tests" "${SRC_ROOT}/"
cp -R "${ROOT_DIR}/Scripts" "${SRC_ROOT}/"

# Remove any macOS Finder junk files inside staging
find "${SRC_ROOT}" -name ".DS_Store" -delete

rm -f "${SRC_ZIP_PATH}"
(
  cd "${SRC_STAGE}"
  zip -r -9 -q "${SRC_ZIP_PATH}" "${APP_NAME}-${APP_VERSION}-Source"
)
rm -rf "${SRC_STAGE}"

echo "=========================================="
echo "打包全部完成！交付物清单："
echo "=========================================="
ls -lh "${DMG_PATH}" "${SRC_ZIP_PATH}"
shasum -a 256 "${DMG_PATH}" "${SRC_ZIP_PATH}"
