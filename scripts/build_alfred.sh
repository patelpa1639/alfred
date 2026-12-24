#!/bin/zsh
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
VERSION="${1:-1.0.0-alfred}"

export ALFRED_APP_NAME="Alfred"
export ALFRED_BUNDLE_ID="com.fieldsignal.alfred"
export ALFRED_SKIP_LLAMA_SERVER="${ALFRED_SKIP_LLAMA_SERVER:-1}"

if security find-identity -v -p codesigning 2>/dev/null | grep -q "Alfred Local Dev"; then
  export ALFRED_SIGN_IDENTITY="${ALFRED_SIGN_IDENTITY:-Alfred Local Dev}"
elif security find-certificate -c "Alfred Local Dev" ~/Library/Keychains/login.keychain-db >/dev/null 2>&1; then
  export ALFRED_SIGN_IDENTITY="${ALFRED_SIGN_IDENTITY:-Alfred Local Dev}"
  export ALFRED_ALLOW_UNTRUSTED_SIGNER="${ALFRED_ALLOW_UNTRUSTED_SIGNER:-1}"
fi

exec "${ROOT_DIR}/scripts/build_app.sh" "${VERSION}"
