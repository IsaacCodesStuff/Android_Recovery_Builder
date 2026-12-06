#!/usr/bin/env bash
set -euo pipefail

# OrangeFox Recovery Project (OFRP) backend — NOT YET VALIDATED.
#
# Verified upstream notes:
# - Sync via: https://gitlab.com/OrangeFox/sync.git (master), ./orangefox_sync.sh --branch <12.1|14.1> --path <dir> (non-root)
# - Env: FOX_BUILD_DEVICE=<codename>
# - Build: mka adbd <target>image
#
# Outstanding work before enabling:
# - Verify Ubuntu 24.04 package compatibility & Soong sandbox behavior on fox_12.1 / fox_14.1
# - Verify fox_<codename>.mk vs twrp_<codename>.mk lunch resolution and OrangeFox-*.zip packaging

echo "::error::OrangeFox (ofrp) backend is not yet implemented and validated on Ubuntu 24.04. See scripts/recoveries/ofrp.sh for status." >&2
exit 1
