#!/bin/bash
# Wrap the SwiftPM binary into "Prushka L.app". No sandbox entitlement.
# Updates the .app in place so a running instance can rebuild itself safely
# (the live process keeps its mapped inode; a new launch loads the new binary).
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "${ROOT}"

# Release by default: unoptimized SwiftUI code is noticeably slower in large forms.
CONFIG="release"
if [[ "${1:-}" == "--debug" ]]; then
  CONFIG="debug"
fi

# The default (swiftbuild) system compiles SwiftTerm's Metal shaders and fails
# when Xcode's optional Metal Toolchain is not installed; the native system
# does not need it, so fall back to it instead of leaving a stale app behind.
BUILD_ARGS=(-c "${CONFIG}")
if ! swift build "${BUILD_ARGS[@]}"; then
  echo "Default build failed; retrying with --build-system native" >&2
  BUILD_ARGS+=(--build-system native)
  swift build "${BUILD_ARGS[@]}"
fi

BIN="$(swift build "${BUILD_ARGS[@]}" --show-bin-path)/PrushkaDev"
APP="${ROOT}/dist/Prushka L.app"
ICON="${ROOT}/Resources/AppIcon.icns"

# Drop the old product name if present; do not wipe Prushka L.app while updating.
rm -rf "${ROOT}/dist/PrushkaDev.app"

mkdir -p "${APP}/Contents/MacOS" "${APP}/Contents/Resources"

# Copy via a temp name then replace, so a partial copy cannot leave a truncated binary.
TMP_BIN="${APP}/Contents/MacOS/PrushkaDev.new"
cp "${BIN}" "${TMP_BIN}"
chmod +x "${TMP_BIN}"
mv -f "${TMP_BIN}" "${APP}/Contents/MacOS/PrushkaDev"

cp "${ROOT}/Info.plist" "${APP}/Contents/Info.plist"
if [[ -f "${ICON}" ]]; then
  cp "${ICON}" "${APP}/Contents/Resources/AppIcon.icns"
fi

# Ad-hoc signature, no entitlements — App Sandbox stays off.
codesign --force --sign - "${APP}"

echo "Built ${APP}"
