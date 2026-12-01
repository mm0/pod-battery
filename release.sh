#!/bin/bash
# Builds a signed, distributable release of Pod Battery.
#
# One-time setup:
#   1. Open Keychain Access → Certificate Assistant → Create a Certificate
#   2. Name: "Pod Battery Developer", Type: Code Signing
#   3. Set CERT below to match that name exactly.
#
# Usage:
#   chmod +x release.sh
#   ./release.sh               # build + sign + zip
#   ./release.sh --publish     # also create a GitHub release (requires gh CLI)

set -euo pipefail

CERT="Pod Battery Developer"
SCHEME="PodBattery"
PROJECT="PodBattery.xcodeproj"
DERIVED="build"
APP_PATH="${DERIVED}/Build/Products/Release/${SCHEME}.app"
VERSION=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" "PodBattery/Info.plist")
ARTIFACT="PodBattery-v${VERSION}.zip"

echo "==> Building Pod Battery v${VERSION}…"
xcodebuild \
    -project "${PROJECT}" \
    -scheme "${SCHEME}" \
    -configuration Release \
    -derivedDataPath "${DERIVED}" \
    clean build \
    2>&1 | grep -E "error:|BUILD SUCCEEDED|BUILD FAILED"

echo "==> Signing with '${CERT}'…"
codesign --deep --force --options runtime --sign "${CERT}" "${APP_PATH}"
codesign --verify --deep --strict "${APP_PATH}"
echo "    Signature OK"

echo "==> Packaging ${ARTIFACT}…"
rm -f "${ARTIFACT}"
ditto -c -k --sequesterRsrc --keepParent "${APP_PATH}" "${ARTIFACT}"

echo
echo "Done: ${ARTIFACT} ($(du -sh "${ARTIFACT}" | cut -f1))"

if [[ "${1:-}" == "--publish" ]]; then
    echo
    echo "==> Publishing GitHub release v${VERSION}…"
    gh release create "v${VERSION}" "${ARTIFACT}" \
        --title "Pod Battery v${VERSION}" \
        --generate-notes
    echo "    Published."
fi
