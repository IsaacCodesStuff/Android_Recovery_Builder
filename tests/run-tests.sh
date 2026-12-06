#!/usr/bin/env bash
set -euo pipefail

# Non-build unit tests for shared validation, dependency conflict detection,
# lunch resolution, and artifact collection.

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

pass() { echo "[PASS] $*"; }
fail() { echo "[FAIL] $*" >&2; exit 1; }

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
  if "$@" >/dev/null 2>&1; then
    pass "$desc"
  else
    fail "$desc (expected success, got failure)"
  fi
}

test_validation() {
  # Valid TWRP inputs
  assert_ok "validate.sh accepts valid TWRP inputs" \
    env RECOVERY_TYPE=twrp MANIFEST_BRANCH=twrp-14.1 \
    DEVICE_TREE=https://github.com/example/android_device_oem_dev \
    DEVICE_TREE_BRANCH=twrp-14.1 DEVICE_CODENAME=dev \
    DEVICE_PATH=device/oem/dev BUILD_TARGET=recovery BUILD_VARIANT=eng \
    bash "${REPO_ROOT}/scripts/common/validate.sh"

  # Reject non-HTTPS URL
  assert_fails "validate.sh rejects ssh/git:// URL" \
    env RECOVERY_TYPE=twrp MANIFEST_BRANCH=twrp-14.1 \
    DEVICE_TREE=git@github.com:example/repo.git \
    DEVICE_TREE_BRANCH=main DEVICE_CODENAME=dev \
    DEVICE_PATH=device/oem/dev BUILD_TARGET=recovery BUILD_VARIANT=eng \
    bash "${REPO_ROOT}/scripts/common/validate.sh"

  # Reject path traversal
  assert_fails "validate.sh rejects '..' in DEVICE_PATH" \
    env RECOVERY_TYPE=twrp MANIFEST_BRANCH=twrp-14.1 \
    DEVICE_TREE=https://github.com/example/repo \
    DEVICE_TREE_BRANCH=main DEVICE_CODENAME=dev \
    DEVICE_PATH=device/oem/../../etc BUILD_TARGET=recovery BUILD_VARIANT=eng \
    bash "${REPO_ROOT}/scripts/common/validate.sh"

  # Reject partial external tree triple
  assert_fails "validate.sh rejects partial KERNEL_TREE inputs" \
    env RECOVERY_TYPE=twrp MANIFEST_BRANCH=twrp-14.1 \
    DEVICE_TREE=https://github.com/example/repo \
    DEVICE_TREE_BRANCH=main DEVICE_CODENAME=dev \
    DEVICE_PATH=device/oem/dev BUILD_TARGET=recovery BUILD_VARIANT=eng \
    KERNEL_TREE_URL=https://github.com/example/kernel \
    bash "${REPO_ROOT}/scripts/common/validate.sh"

  # Reject pbrp target on twrp
  assert_fails "validate.sh rejects pbrp target for twrp" \
    env RECOVERY_TYPE=twrp MANIFEST_BRANCH=twrp-14.1 \
    DEVICE_TREE=https://github.com/example/repo \
    DEVICE_TREE_BRANCH=main DEVICE_CODENAME=dev \
    DEVICE_PATH=device/oem/dev BUILD_TARGET=pbrp BUILD_VARIANT=eng \
    bash "${REPO_ROOT}/scripts/common/validate.sh"
}

test_sync_trees_conflicts() {
  local mock_remote_a="${TMP_DIR}/remote-a"
  local mock_remote_b="${TMP_DIR}/remote-b"
  local build_root="${TMP_DIR}/build-root"

  for repo in "$mock_remote_a" "$mock_remote_b"; do
    mkdir -p "$repo"
    git -C "$repo" init -q -b main
    git -C "$repo" config user.name test
    git -C "$repo" config user.email test@example.com
    echo "repo=$repo" > "${repo}/README.md"
    git -C "$repo" add README.md
    git -C "$repo" commit -q -m init
  done

  mkdir -p "$build_root"
  # shellcheck source=../scripts/common/sync-trees.sh
  source "${REPO_ROOT}/scripts/common/sync-trees.sh"

  # Initial clone
  apply_external_tree "common" "$build_root" "$mock_remote_a" "main" "device/oem/common" "supplement"
  [[ -f "${build_root}/device/oem/common/README.md" ]] || fail "initial external tree clone failed"
  pass "apply_external_tree clones missing destination"

  # Same repo+branch should be idempotent
  apply_external_tree "common" "$build_root" "$mock_remote_a" "main" "device/oem/common" "supplement"
  pass "apply_external_tree skips duplicate clone for matching repo/branch"

  # Different repo in supplement mode must fail
  assert_fails "apply_external_tree aborts on conflict in supplement mode" \
    apply_external_tree "common" "$build_root" "$mock_remote_b" "main" "device/oem/common" "supplement"

  # Different repo in override mode must replace
  apply_external_tree "common" "$build_root" "$mock_remote_b" "main" "device/oem/common" "override"
  grep -q "$mock_remote_b" "${build_root}/device/oem/common/README.md" || fail "override mode did not replace repo"
  pass "apply_external_tree replaces repo in override mode"
}

test_collect_artifacts() {
  local build_root="${TMP_DIR}/art-build"
  local out_dir="${build_root}/out/target/product/testdev"
  local staging="${TMP_DIR}/staging"
  mkdir -p "$out_dir"

  # Missing primary image must fail
  touch "${out_dir}/unrelated.txt"
  assert_fails "collect-artifacts.sh fails when primary image is missing" \
    env BUILD_ROOT="$build_root" DEVICE_CODENAME=testdev RECOVERY_TYPE=twrp \
    BUILD_TARGET=recovery STAGING_DIR="$staging" \
    bash "${REPO_ROOT}/scripts/common/collect-artifacts.sh"

  # Valid non-empty recovery.img + zip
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
  test_sync_trees_conflicts
  test_collect_artifacts
  echo "All unit tests passed."
}

main "$@"
