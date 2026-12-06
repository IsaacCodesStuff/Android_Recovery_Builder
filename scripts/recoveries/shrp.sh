#!/usr/bin/env bash
set -euo pipefail

# SkyHawk Recovery Project (SHRP) backend — NOT YET VALIDATED.
#
# Verified upstream notes:
# - Manifest: https://github.com/SHRP-Reborn/manifest.git (shrp-12.1)
# - Build: lunch omni_<codename>-eng (or twrp_) + mka <target>image
#
# Outstanding work before enabling:
# - Validate shrp-12.1 sync and build on Ubuntu 24.04 without Python 2

echo "::error::SkyHawk (shrp) backend is not yet implemented and validated on Ubuntu 24.04. See scripts/recoveries/shrp.sh for status." >&2
exit 1
