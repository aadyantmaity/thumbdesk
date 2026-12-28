#!/bin/bash
# Picks a signing certificate once and saves the choice for this machine.
# Reusing the same one is what lets macOS permissions survive rebuilds.
set -euo pipefail
cd "$(dirname "$0")/.."
out=Config/Signing.local.xcconfig
[[ -f "$out" ]] && exit 0

identities=$(security find-identity -v -p codesigning)
identity=""
for kind in "Apple Development" "Developer ID Application"; do
  identity=$(sed -n "s/.*\"\($kind: .*\)\"\$/\1/p" <<<"$identities" | head -1)
  [[ -n "$identity" ]] && break
done
if [[ -z "$identity" ]]; then
  echo "No signing certificate found." >&2
  echo "In Xcode, open Settings > Accounts, add your Apple Account, then" >&2
  echo "Manage Certificates > + > Apple Development. A free account works." >&2
  exit 1
fi

# The team ID is the certificate's OU. It can differ from the ID in the name.
team=$(security find-certificate -c "$identity" -p \
  | openssl x509 -noout -subject -nameopt multiline \
  | sed -n 's/.*organizationalUnitName *= *//p' | head -1)
[[ -n "$team" ]] || { echo "Could not read the team from the certificate." >&2; exit 1; }

cat > "$out" <<EOF
CODE_SIGN_STYLE = Manual
CODE_SIGN_IDENTITY = $identity
DEVELOPMENT_TEAM = $team
OTHER_CODE_SIGN_FLAGS = --timestamp=none
EOF
echo "Saved the signing choice (${identity%%:*}) to $out"
