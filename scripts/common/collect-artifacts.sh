#!/usr/bin/env bash
set -euo pipefail

# Discover, validate, and stage recovery-specific build outputs + SHA256SUMS.txt.

target_image_name() {
  case "$1" in
    recovery|pbrp) echo "recovery.img" ;;
    boot) echo "boot.img" ;;
    vendorboot) echo "vendor_boot.img" ;;
    *)
      echo "::error::Unknown BUILD_TARGET: '$1'" >&2
      exit 1
      ;;
  esac
}

copy_matches() {
  local out_dir="$1"
  local staging_dir="$2"
  local pattern="$3"
  local found=0

  while IFS= read -r -d '' file; do
    if [[ -s "$file" ]]; then
      cp -f "$file" "$staging_dir/"
      found=1
    fi
  done < <(find "$out_dir" -maxdepth 1 -type f -name "$pattern" -print0)

  return $(( found == 1 ? 0 : 1 ))
}

main() {
  local build_root="${BUILD_ROOT:?BUILD_ROOT is required}"
  local codename="${DEVICE_CODENAME:?DEVICE_CODENAME is required}"
  local recovery="${RECOVERY_TYPE:?RECOVERY_TYPE is required}"
  local target="${BUILD_TARGET:?BUILD_TARGET is required}"
  local staging_dir="${STAGING_DIR:?STAGING_DIR is required}"

  local out_dir="${build_root}/out/target/product/${codename}"
  if [[ ! -d "$out_dir" ]]; then
    echo "::error::Expected output directory does not exist: $out_dir" >&2
    exit 1
  fi

  rm -rf "$staging_dir"
  mkdir -p "$staging_dir"

  local primary_img
  primary_img="$(target_image_name "$target")"
  local primary_ok=0

  case "$recovery" in
    twrp)
      if copy_matches "$out_dir" "$staging_dir" "$primary_img"; then
        primary_ok=1
      fi
      copy_matches "$out_dir" "$staging_dir" "*installer*.zip" || true
      copy_matches "$out_dir" "$staging_dir" "ramdisk-recovery.*" || true
      copy_matches "$out_dir" "$staging_dir" "vbmeta.*" || true
      ;;
    ofrp)
      if copy_matches "$out_dir" "$staging_dir" "OrangeFox-*.img" || copy_matches "$out_dir" "$staging_dir" "$primary_img"; then
        primary_ok=1
      fi
      copy_matches "$out_dir" "$staging_dir" "OrangeFox-*.zip" || true
      copy_matches "$out_dir" "$staging_dir" "OrangeFox-*.tar" || true
      copy_matches "$out_dir" "$staging_dir" "ramdisk-recovery.*" || true
      ;;
    shrp)
      if copy_matches "$out_dir" "$staging_dir" "$primary_img"; then
        primary_ok=1
      fi
      copy_matches "$out_dir" "$staging_dir" "SHRP*.zip" || true
      copy_matches "$out_dir" "$staging_dir" "ramdisk*.*" || true
      ;;
    pbrp)
      if copy_matches "$out_dir" "$staging_dir" "$primary_img"; then
        primary_ok=1
      fi
      if copy_matches "$out_dir" "$staging_dir" "PBRP*.zip"; then
        primary_ok=1
      fi
      copy_matches "$out_dir" "$staging_dir" "ramdisk-recovery.*" || true
      ;;
    aera)
      if copy_matches "$out_dir" "$staging_dir" "$primary_img"; then
        primary_ok=1
      fi
      ;;
    *)
      echo "::error::Unsupported RECOVERY_TYPE: '$recovery'" >&2
      exit 1
      ;;
  esac

  if [[ "$primary_ok" -ne 1 ]]; then
    echo "::error::No valid primary output found in '$out_dir' for recovery='$recovery', target='$target' (expected '$primary_img')." >&2
    exit 1
  fi

  (
    cd "$staging_dir"
    sha256sum -- * > SHA256SUMS.txt
  )

  echo "Staged artifacts in $staging_dir:"
  cat "${staging_dir}/SHA256SUMS.txt"
}

main "$@"
