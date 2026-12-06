#!/usr/bin/env bash
set -euo pipefail

# Run tools/ldcheck in-place against the built recovery ramdisk.

main() {
  local repo_root="${REPO_ROOT:?REPO_ROOT is required}"
  local build_root="${BUILD_ROOT:?BUILD_ROOT is required}"
  local codename="${DEVICE_CODENAME:?DEVICE_CODENAME is required}"
  local target_rel="${LDCHECK_PATH:-system/bin/qseecomd}"

  local recovery_root="${build_root}/out/target/product/${codename}/recovery/root"
  local ldcheck_bin="${repo_root}/tools/ldcheck"

  if [[ ! -x "$ldcheck_bin" && ! -f "$ldcheck_bin" ]]; then
    echo "::error::ldcheck tool not found at $ldcheck_bin" >&2
    exit 1
  fi

  if [[ ! -d "$recovery_root" ]]; then
    echo "::warning::Recovery root directory not found at $recovery_root; skipping ldcheck."
    return 0
  fi

  if [[ ! -e "${recovery_root}/${target_rel}" ]]; then
    echo "::warning::Target binary '${target_rel}' not present in ${recovery_root}; skipping ldcheck."
    return 0
  fi

  echo "Running ldcheck on ${target_rel} inside ${recovery_root}..."
  (
    cd "$recovery_root"
    python3 "$ldcheck_bin" -p "system/lib64:vendor/lib64:system/lib:vendor/lib" -d "$target_rel"
  )
}

main "$@"
