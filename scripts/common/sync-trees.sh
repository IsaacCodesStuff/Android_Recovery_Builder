#!/usr/bin/env bash
set -euo pipefail

# Clone device tree, inspect upstream dependency declarations, and safely apply
# optional external common/kernel trees without silent overwrites.

normalize_url() {
  local url="$1"
  url="${url%.git}"
  url="${url%/}"
  echo "$url"
}

clone_device_tree() {
  local build_root="$1"
  local dt_url="$2"
  local dt_branch="$3"
  local dt_path="$4"
  local dest="${build_root}/${dt_path}"

  if [[ -d "$dest/.git" ]]; then
    echo "Device tree already exists at $dest; skipping clone."
  else
    mkdir -p "$(dirname "$dest")"
    git clone --depth=1 -b "$dt_branch" "$dt_url" "$dest"
  fi

  local commit_id
  commit_id="$(git -C "$dest" rev-parse HEAD)"
  echo "Device tree commit: $commit_id"
  if [[ -n "${GITHUB_ENV:-}" ]]; then
    echo "DEVICE_COMMIT_ID=$commit_id" >> "$GITHUB_ENV"
  fi
}

apply_external_tree() {
  local label="$1"
  local build_root="$2"
  local url="$3"
  local branch="$4"
  local rel_path="$5"
  local mode="${6:-supplement}"

  if [[ -z "$url" ]]; then
    return 0
  fi

  local dest="${build_root}/${rel_path}"

  if [[ ! -e "$dest" ]]; then
    echo "Cloning optional $label tree ($url @ $branch) -> $rel_path"
    mkdir -p "$(dirname "$dest")"
    git clone --depth=1 -b "$branch" "$url" "$dest"
    return 0
  fi

  # Destination already exists (e.g., from manifest or device-tree dependencies)
  if [[ -d "$dest/.git" ]]; then
    local existing_url existing_branch
    existing_url="$(git -C "$dest" remote get-url origin 2>/dev/null || true)"
    existing_branch="$(git -C "$dest" rev-parse --abbrev-ref HEAD 2>/dev/null || true)"

    if [[ "$(normalize_url "$existing_url")" == "$(normalize_url "$url")" && "$existing_branch" == "$branch" ]]; then
      echo "Optional $label tree at $rel_path already matches $url ($branch); skipping duplicate clone."
      return 0
    fi
  fi

  if [[ "$mode" == "supplement" ]]; then
    echo "::error::Conflict at '$rel_path': destination already exists and EXTERNAL_TREE_MODE is 'supplement'. Set EXTERNAL_TREE_MODE=override to replace it explicitly." >&2
    exit 1
  fi

  echo "Overriding existing $label tree at '$rel_path' with $url ($branch)."
  rm -rf "$dest"
  mkdir -p "$(dirname "$dest")"
  git clone --depth=1 -b "$branch" "$url" "$dest"
}

main() {
  local build_root="${BUILD_ROOT:?BUILD_ROOT is required}"
  clone_device_tree \
    "$build_root" \
    "${DEVICE_TREE:?DEVICE_TREE is required}" \
    "${DEVICE_TREE_BRANCH:?DEVICE_TREE_BRANCH is required}" \
    "${DEVICE_PATH:?DEVICE_PATH is required}"

  apply_external_tree "common" "$build_root" \
    "${COMMON_TREE_URL:-}" "${COMMON_TREE_BRANCH:-}" "${COMMON_PATH:-}" \
    "${EXTERNAL_TREE_MODE:-supplement}"

  apply_external_tree "kernel" "$build_root" \
    "${KERNEL_TREE_URL:-}" "${KERNEL_TREE_BRANCH:-}" "${KERNEL_PATH:-}" \
    "${EXTERNAL_TREE_MODE:-supplement}"
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  main "$@"
fi
