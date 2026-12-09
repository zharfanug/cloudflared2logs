#!/bin/sh
# cloudflared2logs v1.0.0 - https://github.com/zharfanug/cloudflared2logs
# SPDX-License-Identifier: GPL-3.0-or-later

TOOL_NAME=cloudflared2logs
TOOL_REPO=zharfanug/cloudflared2logs
TOOL_VERSION=1.0.0

# Logging and colors.

LOG_FILE=${LOG_FILE:-/tmp/${TOOL_NAME}.log}
LOG_TO_FILE=${LOG_TO_FILE:-false}

# shellcheck disable=SC2034
if [ -t 2 ]; then
  ESC=$(printf '\033')
  R="${ESC}[1;31m"
  G="${ESC}[1;32m"
  Y="${ESC}[1;33m"
  B="${ESC}[1;34m"
  DIM="${ESC}[2m"
  C0="${ESC}[0m"
else
  R='' G='' Y='' B='' DIM='' C0=''
fi

log_format() {
  _zn_level=$1
  shift
  _zn_ts=$(date '+%Y-%m-%d %H:%M:%S %z')
  _zn_msg="$_zn_ts - $_zn_level : $*"

  case $_zn_level in
    WARN)  printf '%s\n' "$_zn_ts - ${Y}WARN${C0} : $*" >&2 ;;
    ERROR) printf '%s\n' "$_zn_ts - ${R}ERROR${C0} : $*" >&2 ;;
    *)     printf '%s\n' "$_zn_msg" ;;
  esac

  if [ "$LOG_TO_FILE" = "true" ]; then
    printf '%s\n' "$_zn_msg" >>"$LOG_FILE"
  fi
}

log()       { log_format INFO "$@"; }
log_warn()  { log_format WARN "$@"; }
log_error() { log_format ERROR "$@"; }

die() {
  log_error "$@"
  exit 1
}

# Dependency guards.

require_cmd() {
  command -v "$1" >/dev/null 2>&1 || die "Required command not found: $1"
}

require_cmd_list() {
  for _zn_cmd do
    require_cmd "$_zn_cmd"
  done
}

is_root() {
  [ "$(id -u)" -eq 0 ]
}

# Downloading release assets and verifying checksums.

# Where release assets come from. ZN_DL_BASE may point to a URL or to a local
# directory holding the same files (offline install).
zn_asset_base() {
  printf '%s\n' "${ZN_DL_BASE:-https://github.com/${TOOL_REPO}/releases/latest/download}"
}

# download URL OUTPUT: curl, falling back to wget. Returns non-zero on failure.
download() {
  _zn_url=$1
  _zn_out=$2

  if command -v curl >/dev/null 2>&1; then
    curl -fsSL --connect-timeout 5 --max-time 60 -o "$_zn_out" "$_zn_url"
  elif command -v wget >/dev/null 2>&1; then
    wget -qO "$_zn_out" --timeout=10 --tries=1 "$_zn_url"
  else
    log_error "Neither curl nor wget is available, please install one of them"
    return 1
  fi
}

# fetch_asset NAME OUTPUT: get one release asset from zn_asset_base.
fetch_asset() {
  _zn_base=$(zn_asset_base)
  if [ -d "$_zn_base" ]; then
    cp "$_zn_base/$1" "$2" 2>/dev/null
  else
    download "$_zn_base/$1" "$2"
  fi
}

# sha256_of FILE: prints the hash, or nothing if no sha256 tool exists.
sha256_of() {
  if command -v sha256sum >/dev/null 2>&1; then
    sha256sum "$1" | awk '{print $1}'
  elif command -v shasum >/dev/null 2>&1; then
    shasum -a 256 "$1" | awk '{print $1}'
  elif command -v sha256 >/dev/null 2>&1; then
    sha256 -q "$1"
  fi
}

# verify_sha256 FILE HASH_FILE: 0 = verified or skipped (with warning),
# 1 = mismatch.
verify_sha256() {
  _zn_expected=$(awk '{print $1; exit}' "$2" 2>/dev/null)
  if [ -z "$_zn_expected" ]; then
    log_warn "Checksum file is empty, checksum NOT verified"
    return 0
  fi

  _zn_actual=$(sha256_of "$1")
  if [ -z "$_zn_actual" ]; then
    log_warn "No sha256 tool found (sha256sum/shasum/sha256), checksum NOT verified"
    return 0
  fi

  if [ "$_zn_expected" != "$_zn_actual" ]; then
    log_error "Checksum mismatch for ${1##*/} (expected $_zn_expected, got $_zn_actual)"
    return 1
  fi

  log "Checksum verified"
}

# Installing a tool: /opt/<tool> as root, ~/.local/<tool> otherwise.

zn_default_prefix() {
  if is_root; then
    printf '%s\n' "/opt/$TOOL_NAME"
  else
    printf '%s\n' "$HOME/.local/$TOOL_NAME"
  fi
}

# bash build if bash exists, POSIX sh build otherwise.
zn_variant() {
  if command -v bash >/dev/null 2>&1; then
    printf 'bash\n'
  else
    printf 'sh\n'
  fi
}

# zn_realdir DIR: physical path (symlinks and trailing slashes resolved),
# empty if DIR doesn't exist.
zn_realdir() {
  (cd "$1" 2>/dev/null && pwd -P)
}

# zn_path_hint BIN_DIR: warn only when typing the tool's name would NOT run
# the copy in BIN_DIR: either BIN_DIR isn't in PATH, or another copy of the
# tool comes earlier in PATH.
zn_path_hint() {
  _zn_bin=$1
  _zn_want=$(zn_realdir "$_zn_bin")
  _zn_first=
  _zn_first_dir=
  _zn_in_path=

  _zn_old_ifs=$IFS
  IFS=:
  set -f
  for _zn_d in $PATH; do
    [ -n "$_zn_d" ] || continue
    _zn_real=$(zn_realdir "$_zn_d")
    [ -n "$_zn_real" ] || continue
    if [ -z "$_zn_first" ] && [ -f "$_zn_d/$TOOL_NAME" ] && [ -x "$_zn_d/$TOOL_NAME" ]; then
      _zn_first=$_zn_d/$TOOL_NAME
      _zn_first_dir=$_zn_real
    fi
    [ "$_zn_real" = "$_zn_want" ] && _zn_in_path=1
  done
  set +f
  IFS=$_zn_old_ifs

  if [ -n "$_zn_in_path" ]; then
    [ "$_zn_first_dir" = "$_zn_want" ] && return 0
    log_warn "$_zn_first comes earlier in your PATH, so '$TOOL_NAME' runs that copy, not $_zn_bin/$TOOL_NAME"
    log_warn "Move $_zn_bin before $(dirname "$_zn_first") in PATH, or remove the other copy"
    return 0
  fi

  if [ -f "$HOME/.bashrc" ]; then
    # shellcheck disable=SC2088
    _zn_rc="~/.bashrc"
  else
    # shellcheck disable=SC2088
    _zn_rc="~/.profile"
  fi

  log_warn "$_zn_bin is not in your PATH. Add it with:"
  # shellcheck disable=SC2016
  printf '\n  echo '\''export PATH="%s:$PATH"'\'' >> %s\n\n' "$_zn_bin" "$_zn_rc" >&2
  log_warn "Then open a new shell. Install as root to get a /usr/local/bin/$TOOL_NAME link for all users instead."
  if [ -n "$_zn_first" ]; then
    log_warn "Until then, '$TOOL_NAME' runs $_zn_first"
  fi
}

# zn_install_files [PREFIX]: download, verify and swap in the latest release,
# and (as root) link it. The part of an install an old copy runs during -U,
# so keep it small and stable. Everything else belongs in zn_post_update.
zn_install_files() {
  _zn_prefix=${1:-$(zn_default_prefix)}
  _zn_variant=$(zn_variant)
  _zn_asset="$TOOL_NAME.$_zn_variant"
  _zn_bin_dir="$_zn_prefix/bin"
  _zn_target="$_zn_bin_dir/$TOOL_NAME"

  _zn_tmp=$(mktemp -d 2>/dev/null) || die "Could not create a temporary directory"
  # shellcheck disable=SC2064
  trap "rm -rf '$_zn_tmp'" EXIT INT TERM

  log "Downloading $_zn_asset from $(zn_asset_base)"
  fetch_asset "$_zn_asset" "$_zn_tmp/$_zn_asset" || die "Failed to download $_zn_asset"

  if fetch_asset "$_zn_asset.sha256" "$_zn_tmp/$_zn_asset.sha256"; then
    verify_sha256 "$_zn_tmp/$_zn_asset" "$_zn_tmp/$_zn_asset.sha256" || die "Aborting install, nothing was changed"
  else
    log_warn "Could not get $_zn_asset.sha256, checksum NOT verified"
  fi

  mkdir -p "$_zn_bin_dir" || die "Could not create $_zn_bin_dir"
  if is_root; then
    # Explicit modes: a hardened umask (e.g. 027) would otherwise leave
    # these 750 and block other users from running the tool.
    chmod 755 "$_zn_prefix" "$_zn_bin_dir" || die "Could not set permissions on $_zn_prefix"
  fi

  # Copy beside the target, then rename: replaces atomically, even while
  # the old copy is running (self-update).
  cp "$_zn_tmp/$_zn_asset" "$_zn_target.new" || die "Could not write to $_zn_bin_dir"
  chmod 755 "$_zn_target.new"
  mv -f "$_zn_target.new" "$_zn_target" || die "Could not install $_zn_target"
  log "Installed $_zn_target ($_zn_variant build)"

  if is_root; then
    ln -sf "$_zn_target" "/usr/local/bin/$TOOL_NAME" || die "Could not link /usr/local/bin/$TOOL_NAME"
    log "Linked /usr/local/bin/$TOOL_NAME"
  fi

  rm -rf "$_zn_tmp"
  trap - EXIT INT TERM
}

# zn_install: fresh install from install.sh (always the newest code). The
# installed copy then runs its own setup (tool_post_install), if it has any.
zn_install() {
  zn_install_files
  _zn_bin="$(zn_default_prefix)/bin/$TOOL_NAME"
  "$_zn_bin" --post-install || die "Setup failed, fix the problem and run: $_zn_bin --post-install"
  is_root || zn_path_hint "$(zn_default_prefix)/bin"
}

# Self-update (-U).

# zn_ver_gt A B: true if version A is newer than B (X.Y.Z, optional "v").
zn_ver_gt() {
  awk -v a="${1#v}" -v b="${2#v}" 'BEGIN {
    na = split(a, x, "."); nb = split(b, y, ".")
    n = na > nb ? na : nb
    for (i = 1; i <= n; i++) {
      if (x[i] + 0 > y[i] + 0) exit 0
      if (x[i] + 0 < y[i] + 0) exit 1
    }
    exit 1
  }'
}

zn_latest_version() {
  _zn_vf=$(mktemp 2>/dev/null) || return 1
  if fetch_asset VERSION "$_zn_vf"; then
    tr -d ' \r\n' <"$_zn_vf"
    rm -f "$_zn_vf"
  else
    rm -f "$_zn_vf"
    return 1
  fi
}

zn_self_update() {
  _zn_self=$(readlink -f "$0" 2>/dev/null) || _zn_self=$0
  _zn_prefix=${_zn_self%/bin/*}

  if [ "$_zn_self" != "$_zn_prefix/bin/$TOOL_NAME" ]; then
    die "$_zn_self is not an installed copy, use the install script instead"
  fi

  if [ ! -w "$_zn_prefix/bin" ]; then
    case $_zn_prefix in
      /opt/*) die "No write access to $_zn_prefix/bin, run as root: sudo $TOOL_NAME -U" ;;
      *) die "No write access to $_zn_prefix/bin, run -U as the user who installed it" ;;
    esac
  fi

  _zn_latest=$(zn_latest_version) || die "Could not get the latest version"
  case $_zn_latest in
    ''|*[!0-9.]*|.*|*.|*..*) die "Got an invalid latest version ('$(printf '%.40s' "$_zn_latest")'), check your network or proxy" ;;
  esac

  if ! zn_ver_gt "$_zn_latest" "$TOOL_VERSION"; then
    log "$TOOL_NAME v$TOOL_VERSION is up to date"
    return 0
  fi

  log "Updating $TOOL_NAME v$TOOL_VERSION -> v$_zn_latest"
  zn_install_files "$_zn_prefix"

  _zn_new="$_zn_prefix/bin/$TOOL_NAME"
  _zn_now=$("$_zn_new" -v 2>/dev/null)
  if [ "$_zn_now" != "$TOOL_NAME v$_zn_latest" ]; then
    die "Update finished but the installed copy reports '${_zn_now:-nothing}', expected v$_zn_latest"
  fi

  # Hand over: the rest of the update runs in the NEW version's code.
  exec "$_zn_new" --post-update "$TOOL_VERSION"
}

# zn_post_update OLD_VERSION: runs in the new copy right after -U swapped it
# in. Tools can define tool_post_update OLD_VERSION for config migrations,
# service restarts, cleanup.
zn_post_update() {
  _zn_old=$1
  [ -n "$_zn_old" ] || die "--post-update needs the previous version"

  _zn_self=$(readlink -f "$0" 2>/dev/null) || _zn_self=$0
  _zn_prefix=${_zn_self%/bin/*}

  if command -v tool_post_update >/dev/null 2>&1; then
    tool_post_update "$_zn_old" \
      || die "Post-update step failed, fix the problem and run: $TOOL_NAME --post-update $_zn_old"
  fi

  is_root || zn_path_hint "$_zn_prefix/bin"
  log "Updated to v$TOOL_VERSION"
}

# zn_post_install: runs in the installed copy right after install.sh put it
# in place. Tools can define tool_post_install for setup (settings files,
# hooks outside $PREFIX).
zn_post_install() {
  if command -v tool_post_install >/dev/null 2>&1; then
    tool_post_install
  fi
}

# Options every tool shares. Each tool defines show_help and calls
# zn_common_opt "$@" before parsing its own arguments.

zn_help_common() {
  cat <<EOF
  -U            Update to the latest release
  -v, --version Show version
  -h, --help    Show this help
EOF
}

zn_common_opt() {
  case $1 in
    -h|--help)
      show_help
      exit 0
      ;;
    -v|--version)
      printf '%s v%s\n' "$TOOL_NAME" "$TOOL_VERSION"
      exit 0
      ;;
    -U)
      zn_self_update
      exit $?
      ;;
    --post-install)
      # Internal, not in help: run by install.sh after installing.
      zn_post_install
      exit $?
      ;;
    --post-update)
      # Internal, not in help: run by the previous version after -U.
      zn_post_update "$2"
      exit $?
      ;;
  esac
}

# install.sh entry point. Built from lib/*.sh + this file, POSIX sh only.

case $1 in
  -h|--help)
    cat <<EOF
Install $TOOL_NAME from https://github.com/$TOOL_REPO

As root:     /opt/$TOOL_NAME/bin/$TOOL_NAME, linked to /usr/local/bin/$TOOL_NAME
As non-root: ~/.local/$TOOL_NAME/bin/$TOOL_NAME

Uses the bash build if bash is available, the POSIX sh build otherwise.
EOF
    exit 0
    ;;
esac

require_cmd_list id mkdir chmod cp mv ln awk mktemp
zn_install
