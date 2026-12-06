#!/usr/bin/env bash
set -euo pipefail

# Prepare Ubuntu 24.04 host environment for Android 12.1+ recovery builds.
# Does not run `apt upgrade` and does not install Python 2.

install_base_packages() {
  local -a pkgs=(
    bc
    bison
    build-essential
    ccache
    curl
    flex
    g++-multilib
    gcc-multilib
    git
    gnupg
    gperf
    imagemagick
    jq
    lib32z1-dev
    liblz4-tool
    libssl-dev
    libxml2-utils
    lzop
    pngcrush
    python-is-python3
    python3
    rsync
    schedtool
    squashfs-tools
    unzip
    xsltproc
    zip
    zlib1g-dev
  )

  if [[ "${RECOVERY_TYPE:-}" == "ofrp" ]]; then
    pkgs+=(aria2)
  fi

  sudo DEBIAN_FRONTEND=noninteractive apt-get update
  sudo DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends "${pkgs[@]}"
}

install_repo_cli() {
  if command -v repo >/dev/null 2>&1; then
    echo "repo CLI already present at $(command -v repo)."
    return 0
  fi

  local repo_bin="/usr/local/bin/repo"
  sudo curl -fsSL "https://storage.googleapis.com/git-repo-downloads/repo" -o "$repo_bin"
  sudo chmod 0755 "$repo_bin"
  echo "Installed repo CLI to $repo_bin."
}

configure_git_identity() {
  local actor="${GITHUB_ACTOR:-recovery-builder}"
  local actor_id="${GITHUB_ACTOR_ID:-0}"

  if ! git config --global user.name >/dev/null 2>&1; then
    git config --global user.name "$actor"
  fi
  if ! git config --global user.email >/dev/null 2>&1; then
    git config --global user.email "${actor_id}+${actor}@users.noreply.github.com"
  fi
  git config --global color.ui false
}

check_12_1_ncurses_compat() {
  local branch="${MANIFEST_BRANCH:-}"
  if [[ "$branch" != *"12.1"* ]]; then
    return 0
  fi

  if ldconfig -p | grep -q 'libncurses\.so\.5' && ldconfig -p | grep -q 'libtinfo\.so\.5'; then
    echo "libncurses.so.5 and libtinfo.so.5 are available."
    return 0
  fi

  echo "::warning::Ubuntu 24.04 does not ship libncurses5/libtinfo5 by default. If Android 12.1 prebuilt host tools fail to load libncurses.so.5 or libtinfo.so.5, jammy compatibility packages will be required."
}

main() {
  install_base_packages
  install_repo_cli
  configure_git_identity
  check_12_1_ncurses_compat
}

main "$@"
