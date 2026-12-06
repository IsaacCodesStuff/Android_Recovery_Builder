# Unified Android Recovery Builder

A modular GitHub Actions build system for modern Android custom recoveries (**Android 12.1 and newer**), running on **Ubuntu 24.04**.

## Supported Recoveries & Status

| Recovery | Workflow | Supported Branches | Status |
| :--- | :--- | :--- | :--- |
| **TWRP** | `.github/workflows/twrp.yml` | `twrp-12.1`, `twrp-14`, `twrp-14.1` | **Implemented** (awaiting live device-tree smoke build) |
| **OrangeFox (OFRP)** | `.github/workflows/ofrp.yml` | `12.1`, `14.1` (planned) | **WIP — Stubbed** (not yet validated on Ubuntu 24.04) |
| **SkyHawk (SHRP)** | `.github/workflows/shrp.yml` | `shrp-12.1` (planned) | **WIP — Stubbed** (not yet validated on Ubuntu 24.04) |
| **PitchBlack (PBRP)** | `.github/workflows/pbrp.yml` | `android-12.1`, `android-14.0` (planned) | **WIP — Stubbed** (not yet validated on Ubuntu 24.04) |
| **AERA** | `.github/workflows/aera.yml` | `aera-16.0` (planned) | **WIP — Stubbed** (pending upstream verification) |

> **Compatibility Boundary:** Android recovery generations older than Android 12.1 (e.g., Android 4.4–11.x, Python 2 builds, legacy OmniROM manifests) are explicitly unsupported.

## Architecture

- `.github/workflows/_build-recovery.yml`: Shared `workflow_call` orchestration (`ubuntu-24.04`, swap, `ccache`, least-privilege `contents: read` build job, isolated `contents: write` release job).
- `.github/workflows/<recovery>.yml`: Recovery-specific `workflow_dispatch` entry points.
- `scripts/common/`: Shared validation (`validate.sh`), host setup (`setup-env.sh`), tree syncing (`sync-trees.sh`), artifact staging (`collect-artifacts.sh`), and `ldcheck` wrapper (`run-ldcheck.sh`).
- `scripts/recoveries/`: Recovery-specific manifest sync and build scripts.
- `tools/ldcheck` & `tools/libneeds`: ELF dynamic-linking inspection utilities.

## Usage (TWRP)

1. Fork this repository and open **Actions → Build TWRP → Run workflow**.
2. Provide your device-tree inputs:
   - `MANIFEST_BRANCH`: `twrp-14.1`, `twrp-14`, or `twrp-12.1`
   - `DEVICE_TREE`: HTTPS URL of your device tree repository
   - `DEVICE_TREE_BRANCH`: Branch name
   - `DEVICE_CODENAME`: `PRODUCT_DEVICE` (e.g., `beryllium`)
   - `DEVICE_PATH`: Relative path (e.g., `device/xiaomi/beryllium`)
   - `BUILD_TARGET`: `recovery`, `boot`, or `vendorboot`
   - `BUILD_VARIANT`: `eng` or `userdebug`
3. **Optional External Common / Kernel Trees:**
   - By default, upstream `twrp.dependencies` / `omni.dependencies` declarations in the device tree are respected.
   - To supply an external common or kernel tree, fill all three fields (`*_URL`, `*_BRANCH`, `*_PATH`).
   - `EXTERNAL_TREE_MODE`:
     - `supplement` (default): Fails if a different repository already occupies the target path.
     - `override`: Explicitly replaces an existing repository at the target path.
4. **Optional Diagnostics (`RUN_LDCHECK`):**
   - Enable `RUN_LDCHECK` and set `LDCHECK_PATH` (default `system/bin/qseecomd`) to inspect missing `.so` dependencies in `recovery/root`.

## Artifacts & Releases

- Every successful build uploads a workflow artifact named `<recovery>-<codename>-<branch>-<YYYYMMDD>-<run_number>` (14-day retention) containing the validated images/ZIPs and `SHA256SUMS.txt`.
- Set `PUBLISH_RELEASE: true` to publish a normal GitHub Release (`prerelease: false`) tagged `<recovery>-<codename>-<run_id>` after artifact verification succeeds.

## Known Limitations

- **Ubuntu 24.04 & Android 12.1:** Ubuntu 24.04 does not ship `libncurses5`/`libtinfo5` by default. `setup-env.sh` checks for `libncurses.so.5`/`libtinfo.so.5` and warns if absent; if your `twrp-12.1` prebuilt host tools fail to link, verified Jammy compatibility packages may be required.
- **Unimplemented Backends:** `ofrp.sh`, `shrp.sh`, `pbrp.sh`, and `aera.sh` intentionally exit non-zero until their Ubuntu 24.04 build procedures are implemented and validated.

## Troubleshooting & Validation

- Run local static and unit tests anytime with:
  ```bash
  bash tests/run-tests.sh
  ```
- Pull requests modifying workflows or scripts automatically run `ci-lint.yml` (`actionlint`, `shellcheck`, `bash -n`, and `tests/run-tests.sh`).
