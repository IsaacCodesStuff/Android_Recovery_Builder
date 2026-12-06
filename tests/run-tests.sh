#!/usr/bin/env bash
set -euo pipefail

# Non-build unit tests for shared validation, dependency resolution,
# Git worktree/detached-HEAD/SHA detection, symlink containment, lunch detection,
# and artifact collection.

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

PASS_COUNT=0

pass() {
  echo "[PASS] $*"
  PASS_COUNT=$((PASS_COUNT + 1))
}

fail() {
  echo "[FAIL] $*" >&2
  exit 1
}

assert_fails() {
  local desc="$1"
  shift
  if ( "$@" ) >/dev/null 2>&1; then
    fail "$desc (expected failure, got success)"
  else
    pass "$desc"
  fi
}

assert_ok() {
  local desc="$1"
  shift
  if ( "$@" ) >/dev/null 2>&1; then
    pass "$desc"
  else
    fail "$desc (expected success, got failure)"
  fi
}

init_mock_repo() {
  local dir="$1"
  local branch="${2:-main}"
  local origin_url="${3:-}"
  mkdir -p "$dir"
  git -C "$dir" init -q -b "$branch"
  git -C "$dir" config user.name test
  git -C "$dir" config user.email test@example.com
  echo "repo=$dir" > "${dir}/README.md"
  git -C "$dir" add README.md
  git -C "$dir" commit -q -m init
  if [[ -n "$origin_url" ]]; then
    git -C "$dir" remote add origin "$origin_url"
  fi
}

test_validation() {
  assert_ok "validate.sh accepts valid TWRP inputs" \
    env RECOVERY_TYPE=twrp MANIFEST_BRANCH=twrp-14.1 \
    DEVICE_TREE=https://github.com/example/android_device_oem_dev \
    DEVICE_TREE_BRANCH=twrp-14.1 DEVICE_CODENAME=dev \
    DEVICE_PATH=device/oem/dev BUILD_TARGET=recovery BUILD_VARIANT=eng \
    bash "${REPO_ROOT}/scripts/common/validate.sh"

  assert_fails "validate.sh rejects ssh/git:// URL" \
    env RECOVERY_TYPE=twrp MANIFEST_BRANCH=twrp-14.1 \
    DEVICE_TREE=git@github.com:example/repo.git \
    DEVICE_TREE_BRANCH=main DEVICE_CODENAME=dev \
    DEVICE_PATH=device/oem/dev BUILD_TARGET=recovery BUILD_VARIANT=eng \
    bash "${REPO_ROOT}/scripts/common/validate.sh"

  assert_fails "validate.sh rejects '..' in DEVICE_PATH" \
    env RECOVERY_TYPE=twrp MANIFEST_BRANCH=twrp-14.1 \
    DEVICE_TREE=https://github.com/example/repo \
    DEVICE_TREE_BRANCH=main DEVICE_CODENAME=dev \
    DEVICE_PATH=device/oem/../../etc BUILD_TARGET=recovery BUILD_VARIANT=eng \
    bash "${REPO_ROOT}/scripts/common/validate.sh"

  assert_fails "validate.sh rejects partial KERNEL_TREE inputs" \
    env RECOVERY_TYPE=twrp MANIFEST_BRANCH=twrp-14.1 \
    DEVICE_TREE=https://github.com/example/repo \
    DEVICE_TREE_BRANCH=main DEVICE_CODENAME=dev \
    DEVICE_PATH=device/oem/dev BUILD_TARGET=recovery BUILD_VARIANT=eng \
    KERNEL_TREE_URL=https://github.com/example/kernel \
    bash "${REPO_ROOT}/scripts/common/validate.sh"

  assert_fails "validate.sh rejects pbrp target for twrp" \
    env RECOVERY_TYPE=twrp MANIFEST_BRANCH=twrp-14.1 \
    DEVICE_TREE=https://github.com/example/repo \
    DEVICE_TREE_BRANCH=main DEVICE_CODENAME=dev \
    DEVICE_PATH=device/oem/dev BUILD_TARGET=pbrp BUILD_VARIANT=eng \
    bash "${REPO_ROOT}/scripts/common/validate.sh"
}

test_url_normalization_and_remotes() {
  # shellcheck source=../scripts/common/sync-trees.sh
  source "${REPO_ROOT}/scripts/common/sync-trees.sh"

  local expected="https://github.com/org/repo"
  [[ "$(normalize_url "https://github.com/org/repo")" == "$expected" ]] || fail "normalize ordinary URL"
  [[ "$(normalize_url "https://github.com/org/repo.git")" == "$expected" ]] || fail "normalize .git URL"
  [[ "$(normalize_url "https://github.com/org/repo/")" == "$expected" ]] || fail "normalize trailing slash URL"
  [[ "$(normalize_url "https://github.com/org/repo.git/")" == "$expected" ]] || fail "normalize .git/ URL"
  [[ "$(normalize_url "https://github.com/org/repo.git///")" == "$expected" ]] || fail "normalize .git/// URL"
  pass "normalize_url handles ordinary, .git, trailing slash, and .git/ URLs"

  local mroot="${TMP_DIR}/manifest-root"
  mkdir -p "${mroot}/.repo/manifests"
  cat > "${mroot}/.repo/manifest.xml" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<manifest>
  <remote name="twrp" fetch="https://github.com/TeamWin" />
  <remote name="aosp" fetch="https://android.googlesource.com" />
  <include name="extra.xml" />
</manifest>
EOF
  cat > "${mroot}/.repo/manifests/extra.xml" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<manifest>
  <remote name="custom" fetch="https://git.example.com/" />
</manifest>
EOF

  # 1. Named remote with HTTPS GitHub fetch URL
  [[ "$(resolve_dep_repo_url "$mroot" "android_device_qcom_twrp-common" "twrp")" == "https://github.com/TeamWin/android_device_qcom_twrp-common" ]] || fail "manifest twrp remote resolution"
  pass "resolve_dep_repo_url resolves manifest remote with GitHub HTTPS fetch"

  # 2. Named remote with non-GitHub HTTPS fetch URL
  [[ "$(resolve_dep_repo_url "$mroot" "platform/bootable/recovery" "aosp")" == "https://android.googlesource.com/platform/bootable/recovery" ]] || fail "manifest aosp remote resolution"
  pass "resolve_dep_repo_url resolves manifest remote with non-GitHub HTTPS fetch"

  # 3. Included manifest remote + namespaced repository path
  [[ "$(resolve_dep_repo_url "$mroot" "team/device_common" "custom")" == "https://git.example.com/team/device_common" ]] || fail "included manifest remote resolution"
  pass "resolve_dep_repo_url resolves remote from included manifest with namespace"

  # 4. Direct HTTPS repository URL
  [[ "$(resolve_dep_repo_url "$mroot" "https://git.example.org/org/repo.git" "twrp")" == "https://git.example.org/org/repo.git" ]] || fail "direct HTTPS URL"
  pass "resolve_dep_repo_url preserves direct HTTPS repository URL"

  # 5. Built-in github and gitlab shorthands
  [[ "$(resolve_dep_repo_url "$mroot" "org/repo" "github")" == "https://github.com/org/repo.git" ]] || fail "github shorthand"
  [[ "$(resolve_dep_repo_url "$mroot" "group/project" "gitlab")" == "https://gitlab.com/group/project.git" ]] || fail "gitlab shorthand"
  pass "resolve_dep_repo_url preserves github and gitlab shorthands"

  # 6. Missing remote definition (no guessing)
  assert_fails "resolve_dep_repo_url rejects unresolved remote name" \
    resolve_dep_repo_url "$mroot" "some_repo" "unguessed-org"
  assert_fails "resolve_dep_repo_url rejects malformed repository value" \
    resolve_dep_repo_url "$mroot" "bad repo name" "github"
  assert_fails "resolve_dep_repo_url rejects gitlab repo without namespace" \
    resolve_dep_repo_url "$mroot" "single_repo" "gitlab"

  # 7. Duplicate remote definitions
  local dup_root="${TMP_DIR}/manifest-dup"
  mkdir -p "${dup_root}/.repo"
  cat > "${dup_root}/.repo/manifest.xml" <<'EOF'
<manifest>
  <remote name="dup" fetch="https://github.com/OrgA" />
  <remote name="dup" fetch="https://github.com/OrgB" />
</manifest>
EOF
  assert_fails "resolve_dep_repo_url rejects duplicate manifest remote definitions" \
    resolve_dep_repo_url "$dup_root" "repo" "dup"

  # 8. Include cycles
  local cyc_root="${TMP_DIR}/manifest-cyc"
  mkdir -p "${cyc_root}/.repo/manifests"
  echo '<manifest><include name="a.xml" /></manifest>' > "${cyc_root}/.repo/manifest.xml"
  echo '<manifest><include name="b.xml" /></manifest>' > "${cyc_root}/.repo/manifests/a.xml"
  echo '<manifest><include name="a.xml" /></manifest>' > "${cyc_root}/.repo/manifests/b.xml"
  assert_fails "resolve_dep_repo_url rejects manifest include cycles" \
    resolve_dep_repo_url "$cyc_root" "repo" "twrp"

  # 9. Include path traversal
  local trav_root="${TMP_DIR}/manifest-trav"
  mkdir -p "${trav_root}/.repo/manifests"
  echo '<manifest><include name="../../escape.xml" /></manifest>' > "${trav_root}/.repo/manifest.xml"
  assert_fails "resolve_dep_repo_url rejects manifest include path traversal" \
    resolve_dep_repo_url "$trav_root" "repo" "twrp"

  # 10. Malformed XML
  local badxml_root="${TMP_DIR}/manifest-badxml"
  mkdir -p "${badxml_root}/.repo"
  echo '<manifest><remote name="x"</manifest>' > "${badxml_root}/.repo/manifest.xml"
  assert_fails "resolve_dep_repo_url rejects malformed manifest XML" \
    resolve_dep_repo_url "$badxml_root" "repo" "x"

  # 11. Unsupported URL schemes in manifest fetch
  local badscheme_root="${TMP_DIR}/manifest-badscheme"
  mkdir -p "${badscheme_root}/.repo"
  echo '<manifest><remote name="insecure" fetch="git://example.com" /></manifest>' > "${badscheme_root}/.repo/manifest.xml"
  assert_fails "resolve_dep_repo_url rejects non-HTTPS manifest fetch scheme" \
    resolve_dep_repo_url "$badscheme_root" "repo" "insecure"
}

test_git_detection_sha_and_symlinks() {
  local build_root="${TMP_DIR}/git-build-root"
  local outside_dir="${TMP_DIR}/outside-dir"
  local wt_base="${TMP_DIR}/git-wt-base"
  local sha_remote="${TMP_DIR}/sha-remote"
  local url_a="https://github.com/example/remote-a.git"
  local url_b="https://github.com/example/remote-b.git"

  mkdir -p "$build_root" "$outside_dir"

  # shellcheck source=../scripts/common/sync-trees.sh
  source "${REPO_ROOT}/scripts/common/sync-trees.sh"

  # 1. Normal clone (.git directory)
  init_mock_repo "${build_root}/device/oem/common" "main" "$url_a"
  assert_ok "is_git_worktree detects .git directory" is_git_worktree "${build_root}/device/oem/common"
  assert_ok "git_matches_spec matches normal clone with .git/ URL" \
    git_matches_spec "${build_root}/device/oem/common" "https://github.com/example/remote-a.git/" "main"

  # 2. Detached HEAD matching and mismatching branch commit
  git -C "${build_root}/device/oem/common" checkout -q --detach HEAD
  assert_ok "git_matches_spec matches detached HEAD pointing to branch commit" \
    git_matches_spec "${build_root}/device/oem/common" "$url_a" "main"

  echo "extra" > "${build_root}/device/oem/common/extra.txt"
  git -C "${build_root}/device/oem/common" add extra.txt
  git -C "${build_root}/device/oem/common" commit -q -m "detached-ahead"
  assert_fails "git_matches_spec rejects detached HEAD on different commit than expected branch" \
    git_matches_spec "${build_root}/device/oem/common" "$url_a" "main"

  # 3. Git worktree-style .git file
  init_mock_repo "$wt_base" "main" "$url_a"
  git -C "$wt_base" worktree add -q -b wt-branch "${build_root}/device/oem/wt"
  [[ -f "${build_root}/device/oem/wt/.git" ]] || fail "expected .git file in worktree fixture"
  assert_ok "is_git_worktree detects worktree .git file" is_git_worktree "${build_root}/device/oem/wt"

  # 4. Commit SHA checkout success, invalid SHA failure, and mismatch
  init_mock_repo "$sha_remote" "main"
  local sha_target
  sha_target="$(git -C "$sha_remote" rev-parse HEAD)"
  clone_repo_at_rev "file://${sha_remote}" "$sha_target" "${build_root}/device/oem/sha-ok"
  [[ "$(git -C "${build_root}/device/oem/sha-ok" rev-parse HEAD)" == "$sha_target" ]] || fail "SHA checkout HEAD mismatch"
  assert_ok "git_matches_spec matches checked-out 40-char SHA" \
    git_matches_spec "${build_root}/device/oem/sha-ok" "file://${sha_remote}" "$sha_target"

  local bad_sha="0000000000000000000000000000000000000000"
  assert_fails "clone_repo_at_rev fails on non-existent 40-char SHA" \
    clone_repo_at_rev "file://${sha_remote}" "$bad_sha" "${build_root}/device/oem/sha-bad"
  assert_fails "git_matches_spec rejects mismatched 40-char SHA" \
    git_matches_spec "${build_root}/device/oem/sha-ok" "file://${sha_remote}" "$bad_sha"

  # 5. Mismatched origin in supplement mode fails
  assert_fails "apply_external_tree aborts on different repo in supplement mode" \
    apply_external_tree "common" "$build_root" "$url_b" "main" "device/oem/common" "supplement"

  # 6. Non-git directory detection and supplement conflict
  mkdir -p "${build_root}/device/oem/nongit"
  echo "plain" > "${build_root}/device/oem/nongit/file.txt"
  assert_fails "is_git_worktree returns false for non-git directory" \
    is_git_worktree "${build_root}/device/oem/nongit"
  assert_fails "apply_external_tree aborts on non-git destination in supplement mode" \
    apply_external_tree "common" "$build_root" "$url_a" "main" "device/oem/nongit" "supplement"

  # 7. Symlink escape and absolute path rejection
  ln -s "$outside_dir" "${build_root}/device/escape-link"
  assert_fails "ensure_safe_dest_containment rejects symlinked parent escaping build_root" \
    ensure_safe_dest_containment "$build_root" "device/escape-link/sub"
  assert_fails "ensure_safe_dest_containment rejects symlink at destination" \
    ensure_safe_dest_containment "$build_root" "device/escape-link"
  assert_fails "ensure_safe_dest_containment rejects absolute path" \
    ensure_safe_dest_containment "$build_root" "/etc/passwd"
  [[ -d "$outside_dir" ]] || fail "outside_dir must remain untouched"

  # 8. Override mode never deletes destination if validation fails
  assert_fails "apply_external_tree in override mode rejects invalid path before deleting" \
    apply_external_tree "common" "$build_root" "$url_b" "main" "device/oem/../../bad" "override"
  [[ -f "${build_root}/device/oem/common/README.md" ]] || fail "existing repo should remain untouched on validation error"
  pass "apply_external_tree preserves existing directory on validation failure"
}

test_dependency_resolution() {
  local dep_root="${TMP_DIR}/dep-root"
  local dt_rel="device/oem/testdev"
  local dt_dir="${dep_root}/${dt_rel}"
  mkdir -p "$dt_dir"

  # shellcheck source=../scripts/common/sync-trees.sh
  source "${REPO_ROOT}/scripts/common/sync-trees.sh"

  # 1. Missing optional dependency file
  assert_ok "resolve_twrp_dependencies succeeds when no dependency file exists" \
    resolve_twrp_dependencies "$dep_root" "$dt_rel" "twrp-14.1"

  # 2. Valid twrp.dependencies using 'revision' (not 'branch') and manifest-defined remote
  mkdir -p "${dep_root}/.repo"
  cat > "${dep_root}/.repo/manifest.xml" <<'EOF'
<manifest>
  <remote name="twrp" fetch="https://github.com/TeamWin" />
</manifest>
EOF
  init_mock_repo "${dep_root}/device/qcom/twrp-common" "android-12.1" "https://github.com/TeamWin/android_device_qcom_twrp-common.git"
  cat > "${dt_dir}/twrp.dependencies" <<'EOF'
[
  {
    "remote": "twrp",
    "repository": "android_device_qcom_twrp-common",
    "target_path": "device/qcom/twrp-common",
    "revision": "android-12.1"
  }
]
EOF
  assert_ok "resolve_twrp_dependencies honors 'revision' and manifest-defined remote" \
    resolve_twrp_dependencies "$dep_root" "$dt_rel" "twrp-14.1"

  # Prove revision wasn't silently replaced by MANIFEST_BRANCH (twrp-14.1)
  cat > "${dt_dir}/twrp.dependencies" <<'EOF'
[
  {
    "remote": "twrp",
    "repository": "android_device_qcom_twrp-common",
    "target_path": "device/qcom/twrp-common",
    "revision": "android-14.0"
  }
]
EOF
  assert_fails "resolve_twrp_dependencies detects mismatch when 'revision' differs from existing branch" \
    resolve_twrp_dependencies "$dep_root" "$dt_rel" "android-12.1"
  rm -f "${dt_dir}/twrp.dependencies"

  # 3. Valid omni.dependencies with existing matching dependency
  init_mock_repo "${dep_root}/kernel/oem/chip" "android-14.0" "https://github.com/org/android_kernel_oem_chip.git"
  cat > "${dt_dir}/omni.dependencies" <<'EOF'
[
  {
    "repository": "org/android_kernel_oem_chip",
    "target_path": "kernel/oem/chip",
    "branch": "android-14.0",
    "remote": "github"
  }
]
EOF
  assert_ok "resolve_twrp_dependencies accepts valid omni.dependencies matching existing repo" \
    resolve_twrp_dependencies "$dep_root" "$dt_rel" "twrp-14.1"

  # 4. Conflicting optional external tree vs upstream dependency
  assert_fails "apply_external_tree fails when external kernel conflicts with upstream dependency" \
    apply_external_tree "kernel" "$dep_root" "https://github.com/other/kernel.git" "main" "kernel/oem/chip" "supplement"
  rm -f "${dt_dir}/omni.dependencies"

  # 5. Malformed JSON
  echo "{ not valid json" > "${dt_dir}/twrp.dependencies"
  assert_fails "resolve_twrp_dependencies rejects malformed JSON" \
    resolve_twrp_dependencies "$dep_root" "$dt_rel" "twrp-14.1"

  # 6. Missing required fields
  echo '[{"repository": "org/repo"}]' > "${dt_dir}/twrp.dependencies"
  assert_fails "resolve_twrp_dependencies rejects missing target_path" \
    resolve_twrp_dependencies "$dep_root" "$dt_rel" "twrp-14.1"

  # 7. Invalid repository URL
  echo '[{"repository": "git://insecure.example/repo.git", "target_path": "device/oem/x"}]' > "${dt_dir}/twrp.dependencies"
  assert_fails "resolve_twrp_dependencies rejects non-https URL" \
    resolve_twrp_dependencies "$dep_root" "$dt_rel" "twrp-14.1"

  # 8. Invalid branch/revision
  echo '[{"repository": "org/repo", "target_path": "device/oem/x", "revision": "bad/../branch"}]' > "${dt_dir}/twrp.dependencies"
  assert_fails "resolve_twrp_dependencies rejects invalid revision" \
    resolve_twrp_dependencies "$dep_root" "$dt_rel" "twrp-14.1"

  # 9. Path traversal and non-canonical path attempts
  echo '[{"repository": "org/repo", "target_path": "device/oem/../../etc", "branch": "main"}]' > "${dt_dir}/twrp.dependencies"
  assert_fails "resolve_twrp_dependencies rejects path traversal" \
    resolve_twrp_dependencies "$dep_root" "$dt_rel" "twrp-14.1"

  echo '[{"repository": "org/repo", "target_path": "device/oem/./common", "branch": "main"}]' > "${dt_dir}/twrp.dependencies"
  assert_fails "resolve_twrp_dependencies rejects '.' path component" \
    resolve_twrp_dependencies "$dep_root" "$dt_rel" "twrp-14.1"

  echo '[{"repository": "org/repo", "target_path": "device//oem/common", "branch": "main"}]' > "${dt_dir}/twrp.dependencies"
  assert_fails "resolve_twrp_dependencies rejects empty path component ('//')" \
    resolve_twrp_dependencies "$dep_root" "$dt_rel" "twrp-14.1"

  echo '[{"repository": "org/repo", "target_path": "device/oem/common/", "branch": "main"}]' > "${dt_dir}/twrp.dependencies"
  assert_fails "resolve_twrp_dependencies rejects trailing slash in target_path" \
    resolve_twrp_dependencies "$dep_root" "$dt_rel" "twrp-14.1"

  # 10. Duplicate dependency target_path (and non-canonical duplicate spelling)
  cat > "${dt_dir}/twrp.dependencies" <<'EOF'
[
  {"repository": "TeamWin/android_device_qcom_twrp-common", "target_path": "device/qcom/twrp-common", "revision": "android-12.1"},
  {"repository": "TeamWin/android_device_qcom_twrp-common", "target_path": "device/qcom/twrp-common", "revision": "android-12.1"}
]
EOF
  assert_fails "resolve_twrp_dependencies rejects duplicate target_path" \
    resolve_twrp_dependencies "$dep_root" "$dt_rel" "twrp-14.1"

  cat > "${dt_dir}/twrp.dependencies" <<'EOF'
[
  {"repository": "TeamWin/android_device_qcom_twrp-common", "target_path": "device/qcom/twrp-common", "revision": "android-12.1"},
  {"repository": "TeamWin/android_device_qcom_twrp-common", "target_path": "device/qcom/./twrp-common/", "revision": "android-12.1"}
]
EOF
  assert_fails "resolve_twrp_dependencies rejects non-canonical duplicate target_path spelling" \
    resolve_twrp_dependencies "$dep_root" "$dt_rel" "twrp-14.1"

  # 11. Conflicting dependency against existing different repo
  cat > "${dt_dir}/twrp.dependencies" <<'EOF'
[
  {"repository": "other/different_common", "target_path": "device/qcom/twrp-common", "revision": "android-12.1"}
]
EOF
  assert_fails "resolve_twrp_dependencies rejects conflicting repo at target_path" \
    resolve_twrp_dependencies "$dep_root" "$dt_rel" "twrp-14.1"
}

test_lunch_detection() {
  local lunch_root="${TMP_DIR}/lunch-root"
  # shellcheck source=../scripts/recoveries/twrp.sh
  source "${REPO_ROOT}/scripts/recoveries/twrp.sh"

  # 1. twrp_<codename>.mk
  local d1="${lunch_root}/d1"
  mkdir -p "$d1"
  touch "${d1}/twrp_alpha.mk"
  [[ "$(resolve_twrp_lunch "$d1" "alpha" "eng")" == "twrp_alpha-eng" ]] || fail "twrp_alpha.mk detection failed"
  pass "resolve_twrp_lunch detects twrp_<codename>.mk"

  # 2. omni_<codename>.mk
  local d2="${lunch_root}/d2"
  mkdir -p "$d2"
  touch "${d2}/omni_beta.mk"
  [[ "$(resolve_twrp_lunch "$d2" "beta" "userdebug")" == "omni_beta-userdebug" ]] || fail "omni_beta.mk detection failed"
  pass "resolve_twrp_lunch detects omni_<codename>.mk"

  # 3. Valid COMMON_LUNCH_CHOICES with tabs, inline comments, and comment-only lines
  local d3="${lunch_root}/d3"
  mkdir -p "$d3"
  printf 'PRODUCT_MAKEFILES := \\\n\t$(LOCAL_DIR)/twrp_gamma.mk\n\nCOMMON_LUNCH_CHOICES := \\\t# header comment\n\t# comment-only line\n\ttwrp_gamma-eng \\\t# inline comment\n\ttwrp_gamma-userdebug # trailing comment\n' > "${d3}/AndroidProducts.mk"
  [[ "$(resolve_twrp_lunch "$d3" "gamma" "userdebug")" == "twrp_gamma-userdebug" ]] || fail "COMMON_LUNCH_CHOICES comment/tab parsing failed"
  pass "resolve_twrp_lunch parses COMMON_LUNCH_CHOICES with tabs, continuations, and inline comments"

  # 4. Wrong variant in COMMON_LUNCH_CHOICES
  local d4="${lunch_root}/d4"
  mkdir -p "$d4"
  cat > "${d4}/AndroidProducts.mk" <<'EOF'
COMMON_LUNCH_CHOICES := \
    twrp_delta-eng
EOF
  assert_fails "resolve_twrp_lunch fails when requested variant is missing" \
    resolve_twrp_lunch "$d4" "delta" "userdebug"

  # 5. Multiple candidates (ambiguous)
  local d5="${lunch_root}/d5"
  mkdir -p "$d5"
  touch "${d5}/twrp_eps.mk" "${d5}/omni_eps.mk"
  assert_fails "resolve_twrp_lunch fails on ambiguous multiple candidates" \
    resolve_twrp_lunch "$d5" "eps" "eng"

  # 6. No candidates
  local d6="${lunch_root}/d6"
  mkdir -p "$d6"
  assert_fails "resolve_twrp_lunch fails when no candidates exist" \
    resolve_twrp_lunch "$d6" "zeta" "eng"

  # 7. Explicit valid lunch combo
  [[ "$(resolve_twrp_lunch "$d5" "eps" "eng" "twrp_eps-eng")" == "twrp_eps-eng" ]] || fail "explicit valid lunch combo failed"
  pass "resolve_twrp_lunch accepts explicit valid LUNCH_COMBO"

  # 8. Explicit invalid lunch combo (wrong variant and malformed)
  assert_fails "resolve_twrp_lunch rejects LUNCH_COMBO with mismatched variant" \
    resolve_twrp_lunch "$d1" "alpha" "userdebug" "twrp_alpha-eng"
  assert_fails "resolve_twrp_lunch rejects malformed LUNCH_COMBO" \
    resolve_twrp_lunch "$d1" "alpha" "eng" "invalid_combo"
}

test_collect_artifacts() {
  local build_root="${TMP_DIR}/art-build"
  local out_dir="${build_root}/out/target/product/testdev"
  local staging="${TMP_DIR}/staging"
  mkdir -p "$out_dir"

  touch "${out_dir}/unrelated.txt"
  assert_fails "collect-artifacts.sh fails when primary image is missing" \
    env BUILD_ROOT="$build_root" DEVICE_CODENAME=testdev RECOVERY_TYPE=twrp \
    BUILD_TARGET=recovery STAGING_DIR="$staging" \
    bash "${REPO_ROOT}/scripts/common/collect-artifacts.sh"

  echo "fake-img" > "${out_dir}/recovery.img"
  echo "fake-zip" > "${out_dir}/twrp-installer-testdev.zip"
  assert_ok "collect-artifacts.sh succeeds with valid recovery.img" \
    env BUILD_ROOT="$build_root" DEVICE_CODENAME=testdev RECOVERY_TYPE=twrp \
    BUILD_TARGET=recovery STAGING_DIR="$staging" \
    bash "${REPO_ROOT}/scripts/common/collect-artifacts.sh"

  [[ -f "${staging}/recovery.img" && -f "${staging}/twrp-installer-testdev.zip" && -s "${staging}/SHA256SUMS.txt" ]] || \
    fail "staged artifacts or SHA256SUMS.txt missing"
  [[ ! -e "${staging}/unrelated.txt" ]] || fail "unrelated.txt should not be staged"
  (cd "$staging" && sha256sum -c SHA256SUMS.txt >/dev/null) || fail "SHA256SUMS.txt verification failed"
  pass "collect-artifacts.sh stages expected files and valid SHA256SUMS.txt"
}

main() {
  test_validation
  test_url_normalization_and_remotes
  test_git_detection_sha_and_symlinks
  test_dependency_resolution
  test_lunch_detection
  test_collect_artifacts
  echo "All ${PASS_COUNT} unit tests passed."
}

main "$@"
