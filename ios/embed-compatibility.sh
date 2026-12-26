#!/bin/bash
set -euo pipefail
dest="${TARGET_BUILD_DIR}/${FRAMEWORKS_FOLDER_PATH}/MobileVLCKit.framework"
if [[ -z "${QILIU_VLC_FRAMEWORK:-}" ]]; then
  if [[ -d "$dest" ]]; then rm -rf "$dest"; fi
  exit 0
fi
test -f "$QILIU_VLC_FRAMEWORK/MobileVLCKit"
mkdir -p "$(dirname "$dest")"
rm -rf "$dest"
ditto "$QILIU_VLC_FRAMEWORK" "$dest"
rm -rf "$dest/Headers" "$dest/Modules" "$dest/PrivateHeaders"
if [[ "${CODE_SIGNING_ALLOWED:-NO}" == "YES" && -n "${EXPANDED_CODE_SIGN_IDENTITY:-}" ]]; then
  /usr/bin/codesign --force --sign "$EXPANDED_CODE_SIGN_IDENTITY" --timestamp=none "$dest"
fi
