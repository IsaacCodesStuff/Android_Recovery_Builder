#!/usr/bin/env bash
set -euo pipefail

# TWRP recovery backend (Android 12.1+ via minimal-manifest-twrp/platform_manifest_twrp_aosp).

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../common/sync-trees.sh
source "${SCRIPT_DIR}/../common/sync-trees.sh"

TWRP_MANIFEST_URL="https://github.com/minimal-manifest-twrp/platform_manifest_twrp_aosp.git"

extract_common_lunch_choices() {
  local ap_mk="$1"
  [[ -f "$ap_mk" ]] || return 0

  # Parse COMMON_LUNCH_CHOICES assignment safely without executing makefile syntax.
  awk '
    { sub(/#.*/, "") }
    /^[[:space:]]*$/ { next }
    /^[[:space:]]*COMMON_LUNCH_CHOICES[[:space:]]*[:+?]?=/ {
      in_block = 1
      sub(/^[[:space:]]*COMMON_LUNCH_CHOICES[[:space:]]*[:+?]?=/, "")
    }
    in_block {
      cont = ($0 ~ /\\[[:space:]]*$/)
      gsub(/\\/, " ")
      n = split($0, parts, /[[:space:]]+/)
      for (i = 1; i <= n; i++) {
        if (parts[i] != "") print parts[i]
      }
      if (!cont) in_block = 0
    }
  ' "$ap_mk"
}

resolve_twrp_lunch() {
  local dt_dir="$1"
  local codename="$2"
  local variant="$3"
  local explicit_combo="${4:-}"

  if [[ -n "$explicit_combo" ]]; then
    if [[ ! "$explicit_combo" =~ ^[A-Za-z0-9_.-]+-(eng|userdebug)$ ]]; then
      echo "::error::Invalid explicit LUNCH_COMBO '$explicit_combo'. Expected format: <product>-(eng|userdebug)." >&2
      exit 1
    fi
    if [[ "$explicit_combo" != *"-${variant}" ]]; then
      echo "::error::Explicit LUNCH_COMBO '$explicit_combo' does not match requested BUILD_VARIANT '$variant'." >&2
      exit 1
    fi
    echo "$explicit_combo"
    return 0
  fi

  local -A seen_candidates=()
  local -a candidates=()
  local -a inspected=()
  local -a all_choices=()

  local twrp_mk="${dt_dir}/twrp_${codename}.mk"
  local omni_mk="${dt_dir}/omni_${codename}.mk"
  local ap_mk="${dt_dir}/AndroidProducts.mk"

  inspected+=("twrp_${codename}.mk" "omni_${codename}.mk" "AndroidProducts.mk")

  if [[ -f "$twrp_mk" ]]; then
    local c="twrp_${codename}-${variant}"
    seen_candidates["$c"]=1
    candidates+=("$c")
  fi

  if [[ -f "$omni_mk" ]]; then
    local c="omni_${codename}-${variant}"
    if [[ -z "${seen_candidates[$c]:-}" ]]; then
      seen_candidates["$c"]=1
      candidates+=("$c")
    fi
  fi

  if [[ -f "$ap_mk" ]]; then
    local choice
    while IFS= read -r choice; do
      [[ -n "$choice" ]] || continue
      all_choices+=("$choice")
      if [[ "$choice" == *"-${variant}" ]]; then
        if [[ -z "${seen_candidates[$choice]:-}" ]]; then
          seen_candidates["$choice"]=1
          candidates+=("$choice")
        fi
      fi
    done < <(extract_common_lunch_choices "$ap_mk")
  fi

  if [[ "${#candidates[@]}" -eq 1 ]]; then
    echo "${candidates[0]}"
    return 0
  fi

  if [[ "${#candidates[@]}" -gt 1 ]]; then
    echo "::error::Ambiguous TWRP lunch candidates detected in '${dt_dir}' for variant '${variant}': ${candidates[*]}. Inspected: ${inspected[*]}. Set LUNCH_COMBO explicitly to select one." >&2
    exit 1
  fi

  local choices_msg="none"
  if [[ "${#all_choices[@]}" -gt 0 ]]; then
    choices_msg="${all_choices[*]}"
  fi
  echo "::error::No TWRP lunch candidate found in '${dt_dir}' for codename='${codename}', variant='${variant}'. Inspected: ${inspected[*]}. COMMON_LUNCH_CHOICES found: ${choices_msg}. Set LUNCH_COMBO explicitly." >&2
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

  resolve_twrp_dependencies "$build_root" "$dt_path" "$branch"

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

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  main "$@"
fi
