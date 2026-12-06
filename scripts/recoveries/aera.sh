#!/usr/bin/env bash
set -euo pipefail

# AERA Recovery backend — NOT YET VALIDATED.
#
# Verified upstream notes (https://aera-recovery.com/wiki):
# - Manifest: https://github.com/AERA-Recovery/android_manifest.git (aera-16.0 verified; aera-15 unverified)
# - Core: https://github.com/AERA-Recovery/android_bootable_recovery (LVGL native UI)
# - Env: export AERA_BUILD_DEVICE=<codename> BEFORE sourcing build/envsetup.sh
# - Lunch: release-qualified combos (e.g., twrp_<codename>-bp2a-eng)
#
# Outstanding work before enabling:
# - Verify AERA 15 branch existence, boot/vendorboot targets, ZIP packaging, and Ubuntu 24.04 runner requirements

echo "::error::AERA (aera) backend is not yet implemented and validated. See scripts/recoveries/aera.sh for status." >&2
exit 1
