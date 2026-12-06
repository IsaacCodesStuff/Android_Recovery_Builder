#!/usr/bin/env bash
set -euo pipefail

# Clone device tree, resolve upstream dependency declarations safely,
# and apply optional external common/kernel trees without silent overwrites.

normalize_url() {
  local url="$1"
  while [[ "$url" == */ ]]; do
    url="${url%/}"
  done
  url="${url%.git}"
  echo "$url"
}

validate_dep_url() {
  local name="$1"
  local val="$2"
  local url_re='^https://[A-Za-z0-9._~:/?#@!$()*+,;=%-]+$'
  if [[ ! "$val" =~ $url_re ]]; then
    echo "::error::$name must be a valid https:// URL without whitespace or shell metacharacters (got: '$val')." >&2
    exit 1
  fi
}

validate_dep_branch() {
  local name="$1"
  local val="$2"
  if [[ ! "$val" =~ ^[A-Za-z0-9._/-]+$ || "$val" == *".."* || "$val" == /* || "$val" == */ ]]; then
    echo "::error::$name contains invalid branch/revision: '$val'." >&2
    exit 1
  fi
}

validate_dep_path() {
  local name="$1"
  local val="$2"
  if [[ ! "$val" =~ ^(device|vendor|kernel|hardware|packages|external)(/[A-Za-z0-9._-]+)+$ ]]; then
    echo "::error::$name must be a canonical relative path under device/, vendor/, kernel/, hardware/, packages/, or external/ without empty components or trailing slashes (got: '$val')." >&2
    exit 1
  fi
  if [[ "$val" =~ (^|/)\.\.?(/|$) ]]; then
    echo "::error::$name must not contain '.' or '..' path components (got: '$val')." >&2
    exit 1
  fi
}

ensure_safe_dest_containment() {
  local build_root="$1"
  local rel_path="$2"

  validate_dep_path "destination" "$rel_path"

  local canon_root
  canon_root="$(cd "$build_root" && pwd -P)"
  local dest="${canon_root}/${rel_path}"

  if [[ -L "$dest" ]]; then
    echo "::error::Destination '$rel_path' is a symlink, which is not permitted." >&2
    exit 1
  fi

  local probe="$dest"
  while [[ ! -e "$probe" ]]; do
    if [[ -L "$probe" ]]; then
      echo "::error::Destination '$rel_path' traverses a dangling symlink at '$probe'." >&2
      exit 1
    fi
    probe="$(dirname "$probe")"
    if [[ "$probe" == "/" ]]; then
      break
    fi
  done

  if [[ ! -d "$probe" ]]; then
    echo "::error::Nearest existing ancestor '$probe' for '$rel_path' is not a directory." >&2
    exit 1
  fi

  local canon_ancestor
  canon_ancestor="$(cd "$probe" && pwd -P)"
  if [[ "$canon_ancestor" != "$canon_root" && "$canon_ancestor" != "${canon_root}/"* ]]; then
    echo "::error::Destination '$rel_path' escapes build root '$canon_root' via symlink (resolved ancestor: '$canon_ancestor')." >&2
    exit 1
  fi
}

is_git_worktree() {
  local dir="$1"
  [[ -d "$dir" && -e "${dir}/.git" ]] || return 1
  local top
  top="$(git -C "$dir" rev-parse --show-toplevel 2>/dev/null || true)"
  [[ -n "$top" ]] || return 1
  local abs_dir abs_top
  abs_dir="$(cd "$dir" && pwd -P)"
  abs_top="$(cd "$top" && pwd -P)"
  [[ "$abs_dir" == "$abs_top" ]]
}

git_matches_spec() {
  local dir="$1"
  local expected_url="$2"
  local expected_rev="$3"

  local existing_url existing_head existing_branch
  existing_url="$(git -C "$dir" remote get-url origin 2>/dev/null || true)"
  [[ -n "$existing_url" ]] || return 1
  [[ "$(normalize_url "$existing_url")" == "$(normalize_url "$expected_url")" ]] || return 1

  existing_branch="$(git -C "$dir" symbolic-ref --short HEAD 2>/dev/null || true)"
  if [[ -n "$existing_branch" && "$existing_branch" == "$expected_rev" ]]; then
    return 0
  fi

  existing_head="$(git -C "$dir" rev-parse HEAD 2>/dev/null || true)"
  [[ -n "$existing_head" ]] || return 1

  if [[ "$existing_head" == "${expected_rev,,}" ]]; then
    return 0
  fi

  local rev_commit
  for ref in "refs/remotes/origin/${expected_rev}" "refs/heads/${expected_rev}" "refs/tags/${expected_rev}"; do
    rev_commit="$(git -C "$dir" rev-parse --verify "${ref}^{commit}" 2>/dev/null || true)"
    if [[ -n "$rev_commit" && "$rev_commit" == "$existing_head" ]]; then
      return 0
    fi
  done

  return 1
}

clone_repo_at_rev() {
  local url="$1"
  local rev="$2"
  local dest="$3"

  mkdir -p "$(dirname "$dest")"

  if [[ "$rev" =~ ^[0-9a-fA-F]{40}$ ]]; then
    local expected_sha="${rev,,}"
    mkdir -p "$dest"
    git -C "$dest" init -q
    git -C "$dest" remote add origin "$url"
    if ! git -C "$dest" fetch --depth=1 origin "$expected_sha"; then
      rm -rf "$dest"
      echo "::error::Failed to fetch commit SHA '$expected_sha' from '$url'." >&2
      exit 1
    fi
    git -C "$dest" checkout -q FETCH_HEAD
    local actual_sha
    actual_sha="$(git -C "$dest" rev-parse HEAD)"
    if [[ "$actual_sha" != "$expected_sha" ]]; then
      rm -rf "$dest"
      echo "::error::Checked-out HEAD '$actual_sha' does not match requested SHA '$expected_sha'." >&2
      exit 1
    fi
  else
    git clone --depth=1 -b "$rev" "$url" "$dest"
  fi
}

clone_device_tree() {
  local build_root="$1"
  local dt_url="$2"
  local dt_branch="$3"
  local dt_path="$4"

  ensure_safe_dest_containment "$build_root" "$dt_path"
  local dest="${build_root}/${dt_path}"

  if is_git_worktree "$dest"; then
    if ! git_matches_spec "$dest" "$dt_url" "$dt_branch"; then
      echo "::error::Existing git repository at '$dest' does not match $dt_url ($dt_branch)." >&2
      exit 1
    fi
    echo "Device tree already exists at $dest and matches $dt_url ($dt_branch); skipping clone."
  elif [[ -e "$dest" ]]; then
    echo "::error::Non-git destination already exists at '$dest'." >&2
    exit 1
  else
    clone_repo_at_rev "$dt_url" "$dt_branch" "$dest"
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

  validate_dep_url "${label}_URL" "$url"
  validate_dep_branch "${label}_BRANCH" "$branch"
  ensure_safe_dest_containment "$build_root" "$rel_path"

  local dest="${build_root}/${rel_path}"

  if [[ ! -e "$dest" ]]; then
    echo "Cloning $label tree ($url @ $branch) -> $rel_path"
    clone_repo_at_rev "$url" "$branch" "$dest"
    return 0
  fi

  if is_git_worktree "$dest" && git_matches_spec "$dest" "$url" "$branch"; then
    echo "$label tree at $rel_path already matches $url ($branch); skipping duplicate clone."
    return 0
  fi

  if [[ "$mode" == "supplement" ]]; then
    if is_git_worktree "$dest"; then
      local found_url
      found_url="$(git -C "$dest" remote get-url origin 2>/dev/null || echo 'unknown')"
      echo "::error::Conflict at '$rel_path': existing git repo ($found_url) does not match $url ($branch) and mode is 'supplement'." >&2
    else
      echo "::error::Conflict at '$rel_path': existing non-git directory/file blocks $label tree and mode is 'supplement'." >&2
    fi
    exit 1
  fi

  if [[ "$mode" != "override" ]]; then
    echo "::error::Invalid external tree mode '$mode' for '$rel_path'." >&2
    exit 1
  fi

  # Re-verify containment immediately before destructive removal.
  ensure_safe_dest_containment "$build_root" "$rel_path"
  echo "Overriding existing $label tree at '$rel_path' with $url ($branch)."
  rm -rf "$dest"
  clone_repo_at_rev "$url" "$branch" "$dest"
}

lookup_manifest_remote_fetch() {
  local build_root="$1"
  local remote_name="$2"
  local manifest_file="${build_root}/.repo/manifest.xml"

  [[ -f "$manifest_file" ]] || return 1

  python3 - "$build_root" "$remote_name" <<'PY'
import os
import sys
import xml.etree.ElementTree as ET

build_root = os.path.realpath(sys.argv[1])
target_remote = sys.argv[2]
repo_dir = os.path.realpath(os.path.join(build_root, ".repo"))
manifests_dir = os.path.realpath(os.path.join(repo_dir, "manifests"))
entry_manifest = os.path.join(repo_dir, "manifest.xml")

if not os.path.isfile(entry_manifest):
    sys.exit(1)

allowed_roots = [repo_dir]
if os.path.isdir(manifests_dir):
    allowed_roots.append(manifests_dir)

def is_within(path, roots):
    for root in roots:
        if path == root or path.startswith(root + os.sep):
            return True
    return False

remotes = {}
active_stack = []

def parse_manifest(path, base_include_dir):
    real_path = os.path.realpath(path)
    if not is_within(real_path, allowed_roots):
        sys.stderr.write(f"::error::Manifest path '{path}' escapes .repo manifest directory.\n")
        sys.exit(2)

    if real_path in active_stack:
        sys.stderr.write(f"::error::Manifest include cycle detected at '{path}'.\n")
        sys.exit(2)

    if not os.path.isfile(real_path):
        sys.stderr.write(f"::error::Included manifest file not found: '{path}'.\n")
        sys.exit(2)

    active_stack.append(real_path)
    try:
        with open(real_path, "r", encoding="utf-8") as fh:
            raw = fh.read()
        if "<!ENTITY" in raw or "<!DOCTYPE" in raw:
            sys.stderr.write(f"::error::DTD/ENTITY declarations are not permitted in manifest '{path}'.\n")
            sys.exit(2)
        root = ET.fromstring(raw)
    except ET.ParseError as exc:
        sys.stderr.write(f"::error::Malformed manifest XML in '{path}': {exc}\n")
        sys.exit(2)

    for elem in root:
        if elem.tag == "remote":
            name = elem.attrib.get("name", "")
            fetch = elem.attrib.get("fetch", "")
            if not name or not fetch:
                sys.stderr.write(f"::error::Manifest <remote> missing 'name' or 'fetch' in '{path}'.\n")
                sys.exit(2)
            if name in remotes:
                sys.stderr.write(f"::error::Duplicate manifest <remote> definition for '{name}'.\n")
                sys.exit(2)
            remotes[name] = fetch
        elif elem.tag == "include":
            inc_name = elem.attrib.get("name", "")
            if not inc_name or os.path.isabs(inc_name) or ".." in inc_name.split("/"):
                sys.stderr.write(f"::error::Unsafe manifest <include> path '{inc_name}' in '{path}'.\n")
                sys.exit(2)
            inc_base = manifests_dir if os.path.isdir(manifests_dir) else base_include_dir
            inc_path = os.path.join(inc_base, inc_name)
            parse_manifest(inc_path, os.path.dirname(os.path.realpath(inc_path)))

    active_stack.pop()

parse_manifest(entry_manifest, repo_dir)

if target_remote in remotes:
    print(remotes[target_remote])
    sys.exit(0)
sys.exit(1)
PY
}

resolve_dep_repo_url() {
  local build_root="$1"
  local repo="$2"
  local remote="${3:-github}"

  if [[ "$repo" == https://* ]]; then
    echo "$repo"
    return 0
  fi

  if [[ "$repo" == *"://"* || "$repo" == git@* ]]; then
    echo "::error::Unsupported dependency repository scheme in '$repo'. Only https:// or repository shorthand is permitted." >&2
    exit 1
  fi

  if [[ ! "$repo" =~ ^[A-Za-z0-9._-]+(/[A-Za-z0-9._-]+)*$ || "$repo" == *".."* ]]; then
    echo "::error::Malformed dependency repository value: '$repo'." >&2
    exit 1
  fi

  if [[ -n "$remote" ]]; then
    local manifest_fetch="" status=0
    manifest_fetch="$(lookup_manifest_remote_fetch "$build_root" "$remote")" || status=$?
    if [[ "$status" -eq 2 ]]; then
      exit 1
    fi
    if [[ "$status" -eq 0 && -n "$manifest_fetch" ]]; then
      if [[ "$manifest_fetch" != https://* ]]; then
        echo "::error::Manifest remote '$remote' uses unsupported non-HTTPS fetch URL '$manifest_fetch'." >&2
        exit 1
      fi
      manifest_fetch="${manifest_fetch%/}"
      echo "${manifest_fetch}/${repo}"
      return 0
    fi
  fi

  case "$remote" in
    ""|github)
      if [[ "$repo" == */* ]]; then
        echo "https://github.com/${repo}.git"
      else
        echo "https://github.com/TeamWin/${repo}.git"
      fi
      ;;
    gitlab)
      if [[ "$repo" == */* ]]; then
        echo "https://gitlab.com/${repo}.git"
      else
        echo "::error::Ambiguous gitlab dependency repository '$repo': must include namespace/repo." >&2
        exit 1
      fi
      ;;
    *)
      echo "::error::Unresolved dependency remote '$remote' for repository '$repo' (not defined in .repo/manifest.xml and not github/gitlab)." >&2
      exit 1
      ;;
  esac
}

resolve_twrp_dependencies() {
  local build_root="$1"
  local dt_path="$2"
  local default_branch="$3"
  local dt_dir="${build_root}/${dt_path}"

  local -a dep_files=()
  [[ -f "${dt_dir}/twrp.dependencies" ]] && dep_files+=("${dt_dir}/twrp.dependencies")
  [[ -f "${dt_dir}/omni.dependencies" ]] && dep_files+=("${dt_dir}/omni.dependencies")

  if [[ "${#dep_files[@]}" -eq 0 ]]; then
    echo "No twrp.dependencies or omni.dependencies found in ${dt_dir}; skipping."
    return 0
  fi

  local -A seen_paths=()
  local dep_file
  for dep_file in "${dep_files[@]}"; do
    echo "Processing dependency manifest: $dep_file"

    if ! jq -e 'type == "array"' "$dep_file" >/dev/null 2>&1; then
      echo "::error::Malformed dependency manifest '$dep_file': root must be a JSON array." >&2
      exit 1
    fi

    local count idx
    count="$(jq 'length' "$dep_file")"
    for (( idx=0; idx<count; idx++ )); do
      if ! jq -e ".[$idx] | type == \"object\" and (.repository | type == \"string\" and length > 0) and (.target_path | type == \"string\" and length > 0)" "$dep_file" >/dev/null 2>&1; then
        echo "::error::Invalid dependency entry at index $idx in '$dep_file': must be an object with non-empty string 'repository' and 'target_path'." >&2
        exit 1
      fi

      local repo target_path branch remote dep_url
      repo="$(jq -r ".[$idx].repository" "$dep_file")"
      target_path="$(jq -r ".[$idx].target_path" "$dep_file")"
      branch="$(jq -r "[.[$idx].revision, .[$idx].branch] | map(select(type == \"string\" and length > 0)) | .[0] // \"\"" "$dep_file")"
      remote="$(jq -r ".[$idx].remote // \"github\"" "$dep_file")"

      if [[ -z "$branch" ]]; then
        branch="$default_branch"
      fi

      validate_dep_path "dependency.target_path" "$target_path"
      validate_dep_branch "dependency.revision" "$branch"
      dep_url="$(resolve_dep_repo_url "$build_root" "$repo" "$remote")"
      validate_dep_url "dependency.repository" "$dep_url"

      if [[ -n "${seen_paths[$target_path]:-}" ]]; then
        echo "::error::Duplicate dependency target_path '$target_path' declared in device-tree dependencies." >&2
        exit 1
      fi
      seen_paths["$target_path"]=1

      apply_external_tree "dependency" "$build_root" "$dep_url" "$branch" "$target_path" "supplement"
    done
  done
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
