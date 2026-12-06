#!/usr/bin/env bash
set -euo pipefail

# PitchBlack Recovery Project (PBRP) backend — NOT YET VALIDATED.
#
# Verified upstream notes:
# - Official manifest: https://github.com/PitchBlackRecoveryProject/manifest_pb.git (android-12.1, android-14.0)
# - Build: lunch pb_<codename>-eng (or twrp_/omni_) + mka pbrp (or mka <target>image)
#
# Outstanding work before enabling:
# - Validate official manifest_pb sync/build on Ubuntu 24.04 and verify mka pbrp vs vendorbootimage outputs

echo "::error::PitchBlack (pbrp) backend is not yet implemented and validated on Ubuntu 24.04. See scripts/recoveries/pbrp.sh for status." >&2
exit 1
