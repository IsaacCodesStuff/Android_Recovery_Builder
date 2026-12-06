#!/usr/bin/env bash
set -euo pipefail

# Validate all user-supplied workflow inputs before any shell or git operations.

die() {
  echo "::error::$*" >&2
  exit 1
}

validate_url() {
  local name="$1"
  local val="$2"
  local url_re='^https://[A-Za-z0-9._~:/?#@!$()*+,;=%-]+$'
  [[ "$val" =~ $url_re ]] || \
    die "$name must be a valid https:// URL without whitespace or shell metacharacters (got: '$val')."
}

validate_branch() {
  local name="$1"
  local val="$2"
  [[ "$val" =~ ^[A-Za-z0-9._/-]+$ ]] || die "$name contains invalid characters: '$val'."
  [[ "$val" != *".."* ]] || die "$name must not contain '..': '$val'."
  [[ "$val" != /* && "$val" != */ ]] || die "$name must not start or end with '/': '$val'."
}

validate_tree_path() {
  local name="$1"
  local val="$2"
  [[ "$val" =~ ^(device|vendor|kernel)/[A-Za-z0-9._/-]+$ ]] || \
    die "$name must start with device/, vendor/, or kernel/ (got: '$val')."
  [[ "$val" != *".."* ]] || die "$name must not contain '..': '$val'."
}

validate_external_triple() {
  local label="$1"
  local url="$2"
  local branch="$3"
  local path="$4"

  if [[ -z "$url" && -z "$branch" && -z "$path" ]]; then
    return 0
  fi

  [[ -n "$url" && -n "$branch" && -n "$path" ]] || \
    die "Optional $label tree requires URL, branch, and path to all be provided together."

  validate_url "${label}_TREE_URL" "$url"
  validate_branch "${label}_TREE_BRANCH" "$branch"
  validate_tree_path "${label}_PATH" "$path"
}

main() {
  local recovery="${RECOVERY_TYPE:-}"
  local manifest_branch="${MANIFEST_BRANCH:-}"
  local dt_url="${DEVICE_TREE:-}"
  local dt_branch="${DEVICE_TREE_BRANCH:-}"
  local codename="${DEVICE_CODENAME:-}"
  local dt_path="${DEVICE_PATH:-}"
  local target="${BUILD_TARGET:-}"
  local variant="${BUILD_VARIANT:-eng}"
  local ext_mode="${EXTERNAL_TREE_MODE:-supplement}"
  local lunch_combo="${LUNCH_COMBO:-}"
  local run_ldcheck="${RUN_LDCHECK:-false}"
  local ldcheck_path="${LDCHECK_PATH:-system/bin/qseecomd}"

  case "$recovery" in
    twrp|ofrp|shrp|pbrp|aera) ;;
    *) die "Unsupported RECOVERY_TYPE: '$recovery'." ;;
  esac

  [[ -n "$manifest_branch" ]] || die "MANIFEST_BRANCH is required."
  validate_branch "MANIFEST_BRANCH" "$manifest_branch"

  [[ -n "$dt_url" ]] || die "DEVICE_TREE is required."
  validate_url "DEVICE_TREE" "$dt_url"

  [[ -n "$dt_branch" ]] || die "DEVICE_TREE_BRANCH is required."
  validate_branch "DEVICE_TREE_BRANCH" "$dt_branch"

  [[ "$codename" =~ ^[A-Za-z0-9_-]+$ ]] || \
    die "DEVICE_CODENAME must match ^[A-Za-z0-9_-]+$ (got: '$codename')."

  [[ -n "$dt_path" ]] || die "DEVICE_PATH is required."
  validate_tree_path "DEVICE_PATH" "$dt_path"

  case "$target" in
    recovery|boot|vendorboot) ;;
    pbrp)
      [[ "$recovery" == "pbrp" ]] || die "BUILD_TARGET 'pbrp' is only valid for PitchBlack (pbrp)."
      ;;
    *) die "Unsupported BUILD_TARGET: '$target'." ;;
  esac

  case "$variant" in
    eng|userdebug) ;;
    *) die "BUILD_VARIANT must be 'eng' or 'userdebug' (got: '$variant')." ;;
  esac

  case "$ext_mode" in
    supplement|override) ;;
    *) die "EXTERNAL_TREE_MODE must be 'supplement' or 'override' (got: '$ext_mode')." ;;
  esac

  if [[ -n "$lunch_combo" ]]; then
    [[ "$lunch_combo" =~ ^[A-Za-z0-9_.-]+-(eng|userdebug)$ ]] || \
      die "LUNCH_COMBO must match <product>-(eng|userdebug) (got: '$lunch_combo')."
  fi

  validate_external_triple "COMMON" "${COMMON_TREE_URL:-}" "${COMMON_TREE_BRANCH:-}" "${COMMON_PATH:-}"
  validate_external_triple "KERNEL" "${KERNEL_TREE_URL:-}" "${KERNEL_TREE_BRANCH:-}" "${KERNEL_PATH:-}"

  if [[ "$run_ldcheck" == "true" ]]; then
    [[ -n "$ldcheck_path" ]] || die "LDCHECK_PATH is required when RUN_LDCHECK is true."
    [[ "$ldcheck_path" != /* && "$ldcheck_path" != *".."* ]] || \
      die "LDCHECK_PATH must be a relative path without '..' (got: '$ldcheck_path')."
  fi

  echo "Input validation passed for recovery='$recovery', branch='$manifest_branch', codename='$codename', target='$target'."
}

main "$@"
