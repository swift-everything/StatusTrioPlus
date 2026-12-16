#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
export BUNDLE_ID=com.lingsmbp.StatusTrio.dev.mac-actions
export APP_NAME="Status Trio Custom" DEVELOPMENT_CODENAME="Mac Actions"
export DISABLE_PRODUCTION_UPDATES=1 PRIVILEGED_HELPER=0
export APP_OUTPUT_PATH="$PWD/dist/Status Trio Custom.app"
if ! xcrun --find actool >/dev/null 2>&1; then
    official="/Applications/StatusTrio.app"
    export STATUS_TRIO_LOCAL_BASE="${STATUS_TRIO_LOCAL_BASE:-$official}"
    export SDKROOT="${SDKROOT:-/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk}"
    test -d "$SDKROOT"
    export STATUS_TRIO_SDK_VERSION_OVERRIDE="$(xcrun --sdk "$SDKROOT" --show-sdk-version)"
fi
exec bash scripts/build-worktree.sh "${1:-release}" no-open
