#!/usr/bin/env bash
set -euo pipefail

# TWRP recovery backend (Android 12.1+ via minimal-manifest-twrp/platform_manifest_twrp_aosp).

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../common/sync-trees.sh
source "${SCRIPT_DIR}/../common/sync-trees.sh"

TWRP_MANIFEST_URL="https://github.com/minimal-manifest-twrp/platform_manifest_twrp_aosp.git"

resolve_twrp_lunch() {
  local dt_dir="$1"
  local codename="$2"
  local variant="$3"
  local explicit_combo="${4:-}"

  if [[ -n "$explicit_combo" ]]; then
    echo "$explicit_combo"
    return 0
  fi

  if [[ -f "${dt_dir}/twrp_${codename}.mk" ]]; then
    echo "twrp_${codename}-${variant}"
    return 0
  fi

  if [[ -f "${dt_dir}/omni_${codename}.mk" ]]; then
    echo "omni_${codename}-${variant}"
    return 0
  fi

  if [[ -f "${dt_dir}/AndroidProducts.mk" ]]; then
    local detected
    detected="$(grep -Eo "[A-Za-z0-9_.-]+-${variant}" "${dt_dir}/AndroidProducts.mk" | head -n 1 || true)"
    if [[ -n "$detected" ]]; then
      echo "$detected"
      return 0
    fi
  fi

  echo "::error::Could not determine TWRP lunch combo in '${dt_dir}' for codename='${codename}', variant='${variant}'. Provide LUNCH_COMBO explicitly or ensure twrp_${codename}.mk / omni_${codename}.mk exists." >&2
  exit 1
}

twrp_make_target() {
  case "$1" in
    recovery) echo "recoveryimage" ;;
    boot) echo "bootimage" ;;
    vendorboot) echo "vendorbootimage" ;;
    *)
      echo "::error::Unsupported TWRP BUILD_TARGET: '$1'" >&2
      exit 1
      ;;
  esac
}

main() {
  local build_root="${BUILD_ROOT:?BUILD_ROOT is required}"
  local branch="${MANIFEST_BRANCH:?MANIFEST_BRANCH is required}"
  local codename="${DEVICE_CODENAME:?DEVICE_CODENAME is required}"
  local dt_path="${DEVICE_PATH:?DEVICE_PATH is required}"
  local variant="${BUILD_VARIANT:-eng}"
  local target="${BUILD_TARGET:-recovery}"

  case "$branch" in
    twrp-12.1|twrp-14|twrp-14.1) ;;
    *)
      echo "::error::Unsupported TWRP MANIFEST_BRANCH: '$branch'. Supported: twrp-12.1, twrp-14, twrp-14.1." >&2
      exit 1
      ;;
  esac

  mkdir -p "$build_root"
  cd "$build_root"

  echo "Initializing TWRP manifest ($TWRP_MANIFEST_URL @ $branch)..."
  repo init --depth=1 -u "$TWRP_MANIFEST_URL" -b "$branch"

  echo "Syncing TWRP source tree..."
  repo sync -c --no-clone-bundle --no-tags --optimized-fetch --prune --force-sync -j"$(nproc)"

  clone_device_tree \
    "$build_root" \
    "${DEVICE_TREE:?DEVICE_TREE is required}" \
    "${DEVICE_TREE_BRANCH:?DEVICE_TREE_BRANCH is required}" \
    "$dt_path"

  apply_external_tree "common" "$build_root" \
    "${COMMON_TREE_URL:-}" "${COMMON_TREE_BRANCH:-}" "${COMMON_PATH:-}" \
    "${EXTERNAL_TREE_MODE:-supplement}"

  apply_external_tree "kernel" "$build_root" \
    "${KERNEL_TREE_URL:-}" "${KERNEL_TREE_BRANCH:-}" "${KERNEL_PATH:-}" \
    "${EXTERNAL_TREE_MODE:-supplement}"

  local dt_dir="${build_root}/${dt_path}"
  if [[ ! -f "${dt_dir}/BoardConfig.mk" ]]; then
    echo "::error::BoardConfig.mk not found in device tree '${dt_dir}'." >&2
    exit 1
  fi

  local lunch_combo make_target
  lunch_combo="$(resolve_twrp_lunch "$dt_dir" "$codename" "$variant" "${LUNCH_COMBO:-}")"
  make_target="$(twrp_make_target "$target")"

  if [[ "${USE_CCACHE:-true}" == "true" ]]; then
    export USE_CCACHE=1
    export CCACHE_EXEC="/usr/bin/ccache"
  fi

  echo "Building TWRP: lunch='$lunch_combo', target='$make_target'..."
  # envsetup.sh is an upstream AOSP script that may reference unset variables
  set +u
  # shellcheck disable=SC1091
  source build/envsetup.sh
  lunch "$lunch_combo"
  set -u

  mka "$make_target"
  echo "TWRP build completed: $make_target"
}

main "$@"
