# Sourced by the other scripts. Finds full Xcode without changing the system setting.
if [[ -z "${DEVELOPER_DIR:-}" ]] && ! xcodebuild -version >/dev/null 2>&1; then
  if [[ -d /Applications/Xcode.app/Contents/Developer ]]; then
    export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
  else
    echo "Xcode is missing. Install it from the App Store, or set DEVELOPER_DIR." >&2
    exit 1
  fi
fi
