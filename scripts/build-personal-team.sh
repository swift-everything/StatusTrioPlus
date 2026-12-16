#!/usr/bin/env bash
# Local, development-signed build. Never install or register anything here.
set -euo pipefail
cd "$(dirname "$0")/.."
ids="$(/usr/bin/security find-identity -v -p codesigning | awk '/"Apple Development: / {print $2}')"
if [[ -z "$ids" ]]; then
    echo "Missing Apple Development identity. Create one in Xcode > Settings > Accounts > Personal Team > Manage Certificates." >&2
    exit 3
fi
if [[ -z "${CODE_SIGN_IDENTITY:-}" ]]; then
    if [[ "$ids" == *$'\n'* ]]; then
        echo "Multiple Apple Development identities. Select one with CODE_SIGN_IDENTITY." >&2
        exit 3
    fi
    CODE_SIGN_IDENTITY="$ids"
fi
[[ "$CODE_SIGN_IDENTITY" =~ ^[a-fA-F0-9]{40}$ ]] &&
    grep -Fxiq -- "$CODE_SIGN_IDENTITY" <<< "$ids" || { echo "Unknown Apple Development identity." >&2; exit 3; }
export CODE_SIGN_IDENTITY STATUS_TRIO_PERSONAL_TEAM=1
export BUNDLE_ID=com.lingsmbp.StatusTrio.dev.personal-actions
export APP_NAME="Status Trio Personal" DEVELOPMENT_CODENAME="Personal"
export PRIVILEGED_HELPER=1 DISABLE_PRODUCTION_UPDATES=1 TELEMETRY_PRODUCTION=0 UNIVERSAL_BUILD=0
export APP_OUTPUT_PATH="$PWD/dist/Status Trio Personal.app"
export STATUS_TRIO_LOCAL_BASE="${STATUS_TRIO_LOCAL_BASE:-/Applications/StatusTrio.app}"
export DEVELOPER_DIR=/Library/Developer/CommandLineTools
export SDKROOT=/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk
export STATUS_TRIO_SDK_VERSION_OVERRIDE="$(xcrun --sdk "$SDKROOT" --show-sdk-version)"
exec bash scripts/build-worktree.sh release no-open
