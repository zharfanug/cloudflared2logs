#!/usr/bin/env bash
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

# Shell side of tools with a Python part (lib/py/*.py + data/<tool>/py/*.py,
# embedded by ./build as the function zn_py_exec, which execs python3 on it).

# zn_require_python: python3 >= 3.7 or die with how to install it.
zn_require_python() {
  if command -v python3 >/dev/null 2>&1; then
    python3 -c 'import sys; sys.exit(sys.version_info < (3, 7))' 2>/dev/null && return 0
    die "$TOOL_NAME needs Python 3.7 or newer, found $(python3 -V 2>&1)"
  fi
  if command -v apt-get >/dev/null 2>&1; then _zn_hint="apt-get install python3"
  elif command -v apk >/dev/null 2>&1; then _zn_hint="apk add python3"
  elif command -v dnf >/dev/null 2>&1; then _zn_hint="dnf install python3"
  elif command -v yum >/dev/null 2>&1; then _zn_hint="yum install python3"
  elif command -v zypper >/dev/null 2>&1; then _zn_hint="zypper install python3"
  elif command -v pacman >/dev/null 2>&1; then _zn_hint="pacman -S python"
  else _zn_hint="your package manager"
  fi
  die "$TOOL_NAME needs python3 (3.7 or newer). Install it with: $_zn_hint"
}

# The Python part, run as: python3 - ARGS (script on stdin).
# -I: ignore PYTHON* variables, user site-packages and the current folder.
zn_py_exec() {
  exec python3 -I -u - "$@" <<'ZN_PY_EOF'
# cloudflared2logs v1.0.0 - https://github.com/zharfanug/cloudflared2logs
# SPDX-License-Identifier: GPL-3.0-or-later

import calendar
import errno
import fcntl
import glob
import gzip
import http.client
import io
import ipaddress
import json
import mmap
import os
import queue
import re
import signal
import socket
import stat
import struct
import subprocess
import sys
import tarfile
import threading
import time
import urllib.error
import urllib.parse
import urllib.request


# Shared Python (standard library only, Python 3.7+): logging, state files,
# stop signals. Concatenated with the other lib/py/*.py files and the tool's
# own data/<tool>/py/*.py into one script, embedded in the shell builds.

# Strings never to print (tokens). Every log line is scrubbed.
ZN_SECRETS = []

def zn_log(level, msg):
    msg = str(msg)
    for s in ZN_SECRETS:
        if s:
            msg = msg.replace(s, '***')
    ts = time.strftime('%Y-%m-%d %H:%M:%S %z')
    out = sys.stdout if level == 'INFO' else sys.stderr
    out.write('%s - %s : %s\n' % (ts, level, msg))
    out.flush()

def log(msg):
    zn_log('INFO', msg)

def log_warn(msg):
    zn_log('WARN', msg)

def log_error(msg):
    zn_log('ERROR', msg)

class ZnFatal(Exception):
    """A problem the user must fix: printed without a traceback, exit 1."""

def zn_read_json(path):
    try:
        with open(path, 'r', encoding='utf-8') as fh:
            return json.load(fh)
    except FileNotFoundError:
        return None
    except (OSError, ValueError) as exc:
        log_warn('Ignoring unreadable state file %s: %s' % (path, exc))
        return None

def zn_write_json(path, obj):
    """Replace path atomically (write beside it, fsync, rename), mode 600."""
    tmp = '%s.tmp' % path
    fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    try:
        with os.fdopen(fd, 'w', encoding='utf-8') as fh:
            json.dump(obj, fh, separators=(',', ':'))
            fh.flush()
            os.fsync(fh.fileno())
    except BaseException:
        try:
            os.unlink(tmp)
        except OSError:
            pass
        raise
    os.rename(tmp, path)

def zn_lock(path):
    """Hold an exclusive lock on path for the life of the process, or None
    if another process holds it."""
    fd = os.open(path, os.O_WRONLY | os.O_CREAT, 0o600)
    try:
        fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except OSError as exc:
        os.close(fd)
        if exc.errno in (errno.EAGAIN, errno.EACCES, errno.EWOULDBLOCK):
            return None
        raise
    return fd

class ZnStop:
    """Set by SIGTERM, SIGINT or SIGHUP; the main loop checks it."""

    def __init__(self):
        self.requested = False
        for sig in (signal.SIGTERM, signal.SIGINT, signal.SIGHUP):
            signal.signal(sig, self._handle)

    def _handle(self, signum, frame):
        self.requested = True

    def sleep(self, seconds):
        """Sleep, waking early (within 0.2 s) when a stop is requested."""
        end = time.monotonic() + seconds
        while not self.requested:
            left = end - time.monotonic()
            if left <= 0:
                break
            time.sleep(min(left, 0.2))

def zn_interval(text):
    """'30', '30s', '5m', '2h', '1d' -> seconds. ValueError if invalid."""
    text = str(text).strip()
    units = {'s': 1, 'm': 60, 'h': 3600, 'd': 86400}
    mult = 1
    if text and text[-1] in units:
        mult = units[text[-1]]
        text = text[:-1]
    if not text or any(c not in '0123456789' for c in text):
        raise ValueError('invalid interval')
    return int(text) * mult


# Follow log files by name, reliably:
# - a file is tracked by identity (device + inode), not by path, so a rename
#   (rotation) is noticed: what is left in the old file is read to the end
#   before the new file at the same path is read from its start;
# - truncation or rewrite in place (copytruncate) is noticed by size and by
#   a fingerprint of the first bytes, and reading restarts from 0;
# - the glob pattern is re-checked on every poll; files that appear while
#   running are read from their start;
# - positions can be saved and resumed, including the rest of a file that
#   was rotated while the process was stopped.

ZN_HEAD = 64            # bytes fingerprinted at the start of each file
ZN_READ_BUDGET = 1 << 20  # max bytes read per file per poll
ZN_MAX_LINE = 1 << 16   # a longer "line" without newline is cut here

class _ZnFile:
    __slots__ = ('path', 'fd', 'dev', 'ino', 'pos', 'buf', 'head')

    def __init__(self, path, fd, dev, ino):
        self.path = path
        self.fd = fd
        self.dev = dev
        self.ino = ino
        self.pos = 0       # offset just past the last line handed out
        self.buf = b''     # bytes read after pos (an unfinished line)
        self.head = b''    # first bytes of the file, up to ZN_HEAD

class ZnTailer:
    def __init__(self, pattern, saved=None):
        """saved: what positions() returned in a previous run, or None for
        a first start (then existing files are followed from their end)."""
        self.pattern = pattern
        self.files = {}   # (dev, ino) -> _ZnFile
        self.more = False  # a read stopped at the budget: poll again soon
        self._resume = saved
        self._started = False

    # ---- public

    def poll(self):
        """Return new complete lines as a list of (path, bytes)."""
        self.more = False
        out = []
        found = self._glob()

        if not self._started:
            self._started = True
            out.extend(self._start(found))
        else:
            # Files gone from the pattern (rotated away or deleted): finish
            # them first, so their last lines come before the new file's.
            for key in [k for k in self.files if k not in found]:
                out.extend(self._finish(self.files.pop(key)))
            for key, (path, st) in found.items():
                f = self.files.get(key)
                if f is not None:
                    f.path = path  # renamed within the pattern
                    continue
                f = self._open(path, st, 0)
                if f is not None:
                    log('Following %s' % path)
                    self.files[key] = f

        for f in list(self.files.values()):
            out.extend(self._read(f))
        return out

    def positions(self):
        return {
            'time': time.time(),
            'files': [
                {'path': f.path, 'dev': f.dev, 'ino': f.ino, 'pos': f.pos,
                 'head': f.head.hex()}
                for f in self.files.values()
            ],
        }

    def close(self):
        for f in self.files.values():
            try:
                os.close(f.fd)
            except OSError:
                pass
        self.files = {}

    # ---- internals

    def _glob(self):
        found = {}
        for path in sorted(glob.glob(self.pattern)):
            try:
                st = os.stat(path)
            except OSError:
                continue
            if stat.S_ISREG(st.st_mode):
                found.setdefault((st.st_dev, st.st_ino), (path, st))
        return found

    def _start(self, found):
        """First poll: resume saved positions, or start at the end."""
        saved = self._resume
        self._resume = None
        out = []
        if saved is None:
            for key, (path, st) in found.items():
                f = self._open(path, st, st.st_size)
                if f is not None:
                    self.files[key] = f
            if self.files:
                log('Following %s (new lines only)' % ', '.join(
                    f.path for f in self.files.values()))
            return out

        since = saved.get('time') or 0
        by_key = {}
        for s in saved.get('files') or []:
            try:
                by_key[(int(s['dev']), int(s['ino']))] = s
            except (KeyError, TypeError, ValueError):
                continue

        # Saved files no longer under the pattern: rotated while stopped.
        # Read the rest of them first, if they can still be found.
        for key, s in by_key.items():
            if key in found:
                continue
            old = self._find_inode(s.get('path') or '', key)
            if old is None:
                log_warn('%s was rotated or removed while stopped; lines written '
                         'to it after the last run could not be read' % s.get('path'))
                continue
            path, st = old
            f = self._open(path, st, int(s.get('pos') or 0), s.get('head'))
            if f is not None:
                log('Reading the rest of %s (rotated while stopped)' % path)
                out.extend(self._finish(f))

        for key, (path, st) in found.items():
            s = by_key.get(key)
            if s is not None:
                start = int(s.get('pos') or 0)
                head = s.get('head')
            elif st.st_mtime >= since - 1:
                start, head = 0, None   # new, or written to, since last run
            else:
                start, head = st.st_size, None
            f = self._open(path, st, start, head)
            if f is not None:
                log('Following %s from byte %d' % (path, f.pos))
                self.files[key] = f
        return out

    def _find_inode(self, path, key):
        d = os.path.dirname(path) or '.'
        try:
            names = os.listdir(d)
        except OSError:
            return None
        for name in names:
            p = os.path.join(d, name)
            try:
                st = os.stat(p)
            except OSError:
                continue
            if (st.st_dev, st.st_ino) == key and stat.S_ISREG(st.st_mode):
                return p, st
        return None

    def _open(self, path, st, start, head_hex=None):
        try:
            fd = os.open(path, os.O_RDONLY)
        except OSError as exc:
            log_error('Cannot open %s: %s' % (path, exc))
            return None
        fst = os.fstat(fd)
        if (fst.st_dev, fst.st_ino) != (st.st_dev, st.st_ino):
            os.close(fd)   # replaced between stat and open: next poll
            return None
        f = _ZnFile(path, fd, fst.st_dev, fst.st_ino)
        if start > fst.st_size:
            start = 0      # truncated since the position was saved
        if head_hex is not None and start > 0:
            try:
                want = bytes.fromhex(head_hex)
            except ValueError:
                want = b''
            if os.pread(fd, len(want), 0) != want:
                start = 0  # different content at the same inode: rewritten
        f.pos = start
        os.lseek(fd, start, os.SEEK_SET)
        self._update_head(f)
        return f

    def _update_head(self, f):
        n = min(ZN_HEAD, f.pos + len(f.buf))
        if len(f.head) < n:
            f.head = os.pread(f.fd, n, 0)

    def _rewritten(self, f):
        try:
            size = os.fstat(f.fd).st_size
        except OSError:
            return False
        if size < f.pos + len(f.buf):
            return True
        return bool(f.head) and os.pread(f.fd, len(f.head), 0) != f.head

    def _read(self, f, final=False):
        out = []
        if self._rewritten(f):
            log_warn('%s was truncated or rewritten, reading it from the start' % f.path)
            f.pos, f.buf, f.head = 0, b'', b''
            os.lseek(f.fd, 0, os.SEEK_SET)
        got = 0
        while True:
            try:
                chunk = os.read(f.fd, 65536)
            except OSError as exc:
                log_error('Cannot read %s: %s' % (f.path, exc))
                break
            if not chunk:
                break
            f.buf += chunk
            got += len(chunk)
            if got >= ZN_READ_BUDGET and not final:
                self.more = True
                break
        if b'\n' in f.buf:
            parts = f.buf.split(b'\n')
            f.buf = parts.pop()
            for line in parts:
                f.pos += len(line) + 1
                out.append((f.path, line))
        while len(f.buf) > ZN_MAX_LINE:
            out.append((f.path, f.buf[:ZN_MAX_LINE]))
            f.buf = f.buf[ZN_MAX_LINE:]
            f.pos += ZN_MAX_LINE
        if final and f.buf:
            out.append((f.path, f.buf))
            f.pos += len(f.buf)
            f.buf = b''
        self._update_head(f)
        return out

    def _finish(self, f):
        """Read a file that is going away to its end, then close it."""
        out = self._read(f, final=True)
        try:
            os.close(f.fd)
        except OSError:
            pass
        return out


# Lines waiting to be delivered. Kept in memory; the tool saves items()
# together with the read positions in one state file, so after a crash or
# restart nothing read is lost (at worst a few lines are sent twice).

ZN_QUEUE_MAX_LINES = 20000
ZN_QUEUE_MAX_BYTES = 8 << 20

class ZnQueue:
    def __init__(self, saved=None):
        saved = saved or {}
        self.items = [str(x) for x in (saved.get('items') or [])]
        self.dropped = int(saved.get('dropped') or 0)
        self.size = sum(len(x) for x in self.items)
        # When the oldest waiting line arrived (for batching). Unknown after
        # a restart: treat as old, send soon.
        self.since = 0.0 if self.items else None

    def __len__(self):
        return len(self.items)

    def add(self, line):
        if self.since is None:
            self.since = time.monotonic()
        self.items.append(line)
        self.size += len(line)
        drop = 0
        while len(self.items) - drop > ZN_QUEUE_MAX_LINES or self.size > ZN_QUEUE_MAX_BYTES:
            self.size -= len(self.items[drop])
            drop += 1
            if drop >= len(self.items):
                break
        if drop:
            if not self.dropped:
                log_warn('Queue full (%d lines waiting), dropping the oldest lines'
                         % len(self.items))
            del self.items[:drop]
            self.dropped += drop

    def done(self, n, rest=None):
        """The first n items were delivered; rest replaces the next item
        (the undelivered part of a line split across messages)."""
        self.size -= sum(len(x) for x in self.items[:n])
        del self.items[:n]
        if rest is not None and self.items:
            self.size += len(rest) - len(self.items[0])
            self.items[0] = rest
        if not self.items:
            self.since = None

    def state(self):
        return {'items': self.items, 'dropped': self.dropped}


# HTTP with urllib (no third-party packages). Honors https_proxy etc.

def zn_post_form(url, fields, timeout=15):
    """POST form fields. Returns (status, parsed JSON or None, error text).
    status is None when no HTTP response came back at all."""
    data = urllib.parse.urlencode(fields).encode('utf-8')
    req = urllib.request.Request(url, data=data, method='POST')
    req.add_header('User-Agent', 'zn-tools')
    try:
        with urllib.request.urlopen(req, timeout=timeout) as resp:
            status, body = resp.status, resp.read()
    except urllib.error.HTTPError as exc:
        status = exc.code
        try:
            body = exc.read()
        except (OSError, http.client.HTTPException):
            body = b''
    except urllib.error.URLError as exc:
        return None, None, str(exc.reason)
    except (OSError, socket.timeout, http.client.HTTPException, ValueError) as exc:
        return None, None, str(exc) or exc.__class__.__name__
    try:
        doc = json.loads(body.decode('utf-8', 'replace'))
    except ValueError:
        doc = None
    return status, doc, '' if doc is not None else body[:200].decode('utf-8', 'replace')

def zn_get(url, timeout=15, max_bytes=256 << 20, headers=None):
    """GET url. Returns (status, body bytes, error text); status is None
    when no HTTP response came back. A body over max_bytes is an error."""
    req = urllib.request.Request(url, method='GET')
    req.add_header('User-Agent', 'zn-tools')
    for k, v in (headers or {}).items():
        req.add_header(k, v)
    try:
        with urllib.request.urlopen(req, timeout=timeout) as resp:
            status, body = resp.status, resp.read(max_bytes + 1)
    except urllib.error.HTTPError as exc:
        try:
            body = exc.read(4096)
        except (OSError, http.client.HTTPException):
            body = b''
        return exc.code, body, 'HTTP %s' % exc.code
    except urllib.error.URLError as exc:
        return None, b'', str(exc.reason)
    except (OSError, socket.timeout, http.client.HTTPException, ValueError) as exc:
        return None, b'', str(exc) or exc.__class__.__name__
    if len(body) > max_bytes:
        return status, b'', 'response larger than %d bytes' % max_bytes
    return status, body, ''


# Reader for MaxMind DB (.mmdb) files, the format of MaxMind GeoLite2 and
# DB-IP Lite. Standard library only; spec:
# https://maxmind.github.io/MaxMind-DB/

MMDB_MARKER = b'\xab\xcd\xefMaxMind.com'

class MmdbError(Exception):
    pass

class Mmdb:
    def __init__(self, path):
        with open(path, 'rb') as fh:
            try:
                self.buf = mmap.mmap(fh.fileno(), 0, access=mmap.ACCESS_READ)
            except ValueError:
                raise MmdbError('%s is empty' % path)
        start = self.buf.rfind(MMDB_MARKER, max(0, len(self.buf) - 128 * 1024))
        if start < 0:
            raise MmdbError('%s is not a MaxMind DB file' % path)
        meta_start = start + len(MMDB_MARKER)
        meta, _ = self._decode(meta_start, meta_start)
        try:
            self.node_count = int(meta['node_count'])
            self.record_size = int(meta['record_size'])
            self.ip_version = int(meta['ip_version'])
            self.db_type = str(meta.get('database_type', ''))
            self.build_epoch = int(meta.get('build_epoch', 0))
        except (KeyError, TypeError, ValueError):
            raise MmdbError('%s: bad metadata' % path)
        if self.record_size not in (24, 28, 32):
            raise MmdbError('%s: unsupported record size %d' % (path, self.record_size))
        self.node_bytes = self.record_size * 2 // 8
        self.tree_size = self.node_bytes * self.node_count
        self.data_start = self.tree_size + 16
        if self.data_start > start:
            raise MmdbError('%s: truncated' % path)
        self._v4_start = None
        self._cache = {}

    def close(self):
        self.buf.close()

    # ---- search tree

    def _record(self, node, bit):
        b = self.buf
        off = node * self.node_bytes
        if self.record_size == 24:
            off += bit * 3
            return (b[off] << 16) | (b[off + 1] << 8) | b[off + 2]
        if self.record_size == 28:
            if bit == 0:
                return ((b[off + 3] & 0xF0) << 20) | (b[off] << 16) | (b[off + 1] << 8) | b[off + 2]
            return ((b[off + 3] & 0x0F) << 24) | (b[off + 4] << 16) | (b[off + 5] << 8) | b[off + 6]
        return struct.unpack_from('>I', b, off + bit * 4)[0]

    def _ipv4_start(self):
        if self._v4_start is None:
            node = 0
            if self.ip_version == 6:
                for _ in range(96):
                    if node >= self.node_count:
                        break
                    node = self._record(node, 0)
            self._v4_start = node
        return self._v4_start

    def lookup(self, ip):
        """Record for ip (a string) as a dict, or None. ValueError if ip is
        not an IP address."""
        addr = ipaddress.ip_address(ip)
        packed = addr.packed
        if addr.version == 6 and self.ip_version == 4:
            return None
        node = self._ipv4_start() if addr.version == 4 else 0
        bits = len(packed) * 8
        i = 0
        while i < bits and node < self.node_count:
            bit = (packed[i >> 3] >> (7 - (i & 7))) & 1
            node = self._record(node, bit)
            i += 1
        if node <= self.node_count:
            return None   # == node_count: no data; < : ran out of bits
        off = node - self.node_count - 16 + self.data_start
        hit = self._cache.get(off)
        if hit is None:
            hit, _ = self._decode(off, self.data_start)
            if len(self._cache) > 4096:
                self._cache.clear()
            self._cache[off] = hit
        return hit

    # ---- data section

    def _decode(self, off, base):
        """Decode the value at off. Pointers are relative to base. Returns
        (value, offset after it)."""
        b = self.buf
        ctrl = b[off]
        off += 1
        kind = ctrl >> 5
        if kind == 1:   # pointer
            ss = (ctrl >> 3) & 3
            v = ctrl & 7
            if ss == 0:
                ptr = (v << 8) | b[off]
            elif ss == 1:
                ptr = ((v << 16) | (b[off] << 8) | b[off + 1]) + 2048
            elif ss == 2:
                ptr = ((v << 24) | (b[off] << 16) | (b[off + 1] << 8) | b[off + 2]) + 526336
            else:
                ptr = struct.unpack_from('>I', b, off)[0]
            value, _ = self._decode(base + ptr, base)
            return value, off + ss + 1
        if kind == 0:   # extended type
            kind = 7 + b[off]
            off += 1
        size = ctrl & 0x1F
        if size >= 29:
            n = size - 28
            extra = int.from_bytes(b[off:off + n], 'big')
            off += n
            size = {1: 29, 2: 285, 3: 65821}[n] + extra

        if kind == 2:    # utf-8 string
            return b[off:off + size].decode('utf-8', 'replace'), off + size
        if kind == 3:    # double
            return struct.unpack_from('>d', b, off)[0], off + 8
        if kind == 4:    # bytes
            return bytes(b[off:off + size]), off + size
        if kind in (5, 6, 9, 10):   # unsigned ints
            return int.from_bytes(b[off:off + size], 'big'), off + size
        if kind == 8:    # int32
            return int.from_bytes(b[off:off + size], 'big', signed=size == 4), off + size
        if kind == 7:    # map
            out = {}
            for _ in range(size):
                key, off = self._decode(off, base)
                out[key], off = self._decode(off, base)
            return out, off
        if kind == 11:   # array
            arr = []
            for _ in range(size):
                item, off = self._decode(off, base)
                arr.append(item)
            return arr, off
        if kind == 14:   # boolean
            return bool(size), off
        if kind == 15:   # float
            return struct.unpack_from('>f', b, off)[0], off + 4
        raise MmdbError('unknown data type %d' % kind)


# User-Agent -> "Browser 1.2 on OS 3.4 [PC|Mobile|Tablet|Bot]".
# Small and built in (no third-party package): covers the browsers, systems
# and bots seen in practice; anything else is shown as "Other".

UA_BOT = re.compile(
    r'bot\b|bot/|crawl|spider|slurp|scan|monitor|preview|fetch|curl/|wget/|python-|'
    r'go-http-client|okhttp|java/|libwww|httpclient|axios/|node-fetch|headless|'
    r'facebookexternalhit|whatsapp|telegram|discord|lighthouse|uptime|zgrab|masscan|'
    r'nmap|nuclei|httpx|censys|expanse|palo alto|l9explore', re.I)

# (name, pattern with the version as group 1); first match wins, so more
# specific browsers come before the engines they are built on.
UA_BROWSERS = [
    ('Edge', r'\bEdg(?:e|A|iOS)?/([\d.]+)'),
    ('Opera', r'\bOPR/([\d.]+)'),
    ('Opera', r'\bOpera[/ ]([\d.]+)'),
    ('Samsung Internet', r'\bSamsungBrowser/([\d.]+)'),
    ('UC Browser', r'\bUCBrowser/([\d.]+)'),
    ('Yandex Browser', r'\bYaBrowser/([\d.]+)'),
    ('Vivaldi', r'\bVivaldi/([\d.]+)'),
    ('Brave', r'\bBrave/([\d.]+)'),
    ('Facebook', r'\bFBAV/([\d.]+)'),
    ('Instagram', r'\bInstagram ([\d.]+)'),
    ('Chrome Mobile iOS', r'\bCriOS/([\d.]+)'),
    ('Firefox iOS', r'\bFxiOS/([\d.]+)'),
    ('Firefox Mobile', r'\bMobile;.*\bFirefox/([\d.]+)'),
    ('Firefox', r'\bFirefox/([\d.]+)'),
    ('Chrome Mobile WebView', r'; wv\).*\bChrome/([\d.]+)'),
    ('Chrome Mobile', r'\bChrome/([\d.]+).*\bMobile\b'),
    ('Chromium', r'\bChromium/([\d.]+)'),
    ('Chrome', r'\bChrome/([\d.]+)'),
    ('Mobile Safari', r'\bVersion/([\d.]+).*\bMobile/.*\bSafari/'),
    ('Mobile Safari UI/WKWebView', r'\b(?:iPhone|iPad|iPod)\b.*AppleWebKit/(?!.*Safari/)()'),
    ('Safari', r'\bVersion/([\d.]+).*\bSafari/'),
    ('IE', r'\bMSIE ([\d.]+)'),
    ('IE', r'\bTrident/.*\brv:([\d.]+)'),
    ('curl', r'^curl/([\d.]+)'),
    ('Wget', r'^Wget/([\d.]+)'),
    ('Python Requests', r'^python-requests/([\d.]+)'),
    ('Python urllib', r'^Python-urllib/([\d.]+)'),
    ('Go-http-client', r'^Go-http-client/([\d.]+)'),
    ('okhttp', r'^okhttp/([\d.]+)'),
]
UA_BROWSERS = [(n, re.compile(p)) for n, p in UA_BROWSERS]

UA_WINDOWS = {'10.0': '10', '6.3': '8.1', '6.2': '8', '6.1': '7', '6.0': 'Vista',
              '5.2': 'XP', '5.1': 'XP'}

def _ver(v, parts=3):
    """'13_2_3' or '120.0.6099.109' -> '13.2.3' / '120.0.6099'."""
    v = (v or '').replace('_', '.').strip('.')
    return '.'.join(v.split('.')[:parts]) if v else ''

def ua_os(ua):
    m = re.search(r'\b(?:iPhone|CPU) OS (\d+[_\d]*)', ua) or re.search(r'\biPad.*? OS (\d+[_\d]*)', ua)
    if m or re.search(r'\b(?:iPhone|iPad|iPod)\b', ua):
        return 'iOS', _ver(m.group(1)) if m else ''
    m = re.search(r'\bAndroid[ /]?([\d.]+)?', ua)
    if m:
        return 'Android', _ver(m.group(1))
    m = re.search(r'\bWindows NT ([\d.]+)', ua)
    if m:
        return 'Windows', UA_WINDOWS.get(m.group(1), m.group(1))
    if 'Windows' in ua:
        return 'Windows', ''
    m = re.search(r'\bMac OS X (\d+[_.\d]*)', ua)
    if m:
        return 'Mac OS X', _ver(m.group(1))
    if 'Macintosh' in ua:
        return 'Mac OS X', ''
    m = re.search(r'\bCrOS \S+ ([\d.]+)', ua)
    if m:
        return 'Chrome OS', _ver(m.group(1))
    for name, pat in (('Ubuntu', r'\bUbuntu\b'), ('Fedora', r'\bFedora\b'), ('Debian', r'\bDebian\b')):
        if re.search(pat, ua):
            return name, ''
    if 'Linux' in ua or 'X11' in ua:
        return 'Linux', ''
    return 'Other', ''

def ua_device(ua, bot):
    if bot:
        return 'Bot'
    if re.search(r'\biPad\b|\bTablet\b|\bKindle\b|\bSilk/', ua) or \
            ('Android' in ua and 'Mobile' not in ua):
        return 'Tablet'
    if re.search(r'\bMobi|\biPhone\b|\biPod\b|\bAndroid\b|\bPhone\b', ua):
        return 'Mobile'
    return 'PC'

def format_ua(ua):
    ua = (ua or '').strip()
    if not ua:
        return '-'
    bot = bool(UA_BOT.search(ua))
    browser = ''
    for name, pat in UA_BROWSERS:
        m = pat.search(ua)
        if m:
            browser = ('%s %s' % (name, _ver(m.group(1)))).strip()
            break
    if not browser:
        if bot:
            # Name the bot: the first product token that mentions it, e.g.
            # "Googlebot/2.1", "Bytespider", "AhrefsBot/7.0".
            m = re.search(r'([A-Za-z][\w.-]*(?:bot|crawler|spider|Bot|Crawler|Spider)[\w.-]*)(?:/([\d.]+))?', ua)
            if m:
                browser = ('%s %s' % (m.group(1), _ver(m.group(2) or ''))).strip()
            else:
                # The product token holding the bot word: "zgrab/0.x" -> zgrab.
                hit = UA_BOT.search(ua)
                tok = [t for t in re.split(r'[\s;()+]+', ua) if hit.group(0).lower() in t.lower()]
                browser = (tok[0].split('/', 1)[0] if tok else '')[:40] or 'Other'
        else:
            browser = 'Other'
    name, ver = ua_os(ua)
    return '%s on %s [%s]' % (browser, ('%s %s' % (name, ver)).strip(), ua_device(ua, bot))


# Country and network (ASN) of client IPs.
# 1. ifconfig.co: at most one request per GEO_GAP seconds (its fair-use
#    limit); answers are cached on disk for GEO_KEEP.
# 2. Otherwise, or when ifconfig.co fails: the local IP database
#    (MaxMind GeoLite2 with a license key, else DB-IP Lite), downloaded at
#    install and refreshed monthly.

GEO_URL = 'https://ifconfig.co/json'
GEO_GAP = 60               # seconds between ifconfig.co requests
GEO_TIMEOUT = 5            # seconds per ifconfig.co request
GEO_KEEP = 30 * 86400      # keep ifconfig.co answers this long
GEO_CACHE_MAX = 20000      # IPs in the cache file
DB_MAX_AGE = 32 * 86400    # refresh the IP database after this
DB_CHECK_EVERY = 86400     # how often a running service checks its age

DBIP_URL = 'https://download.db-ip.com/free/dbip-{kind}-lite-{month}.mmdb.gz'
MAXMIND_URL = ('https://download.maxmind.com/app/geoip_download'
               '?edition_id={edition}&license_key={key}&suffix=tar.gz')
DB_KINDS = (('country', 'GeoLite2-Country'), ('asn', 'GeoLite2-ASN'))

def geo_empty():
    return {'country_iso': '', 'country': '', 'asn': '', 'asn_org': '', 'region': '', 'source': ''}

def is_public_ip(ip):
    try:
        a = ipaddress.ip_address(ip)
    except ValueError:
        return False
    return a.is_global

# ---- local database: download

def read_maxmind_key(home):
    try:
        with open(os.path.join(home, 'conf', 'maxmind.key'), 'r', encoding='utf-8') as fh:
            return fh.read().strip()
    except OSError:
        return ''

def _months(now):
    """This month and the one before (a new month's file comes out on the
    1st or 2nd)."""
    t = time.gmtime(now)
    y, m = t.tm_year, t.tm_mon
    py, pm = (y, m - 1) if m > 1 else (y - 1, 12)
    return ['%04d-%02d' % (y, m), '%04d-%02d' % (py, pm)]

def _fetch_dbip(kind):
    base = os.environ.get('CF2L_DBIP_URL') or DBIP_URL
    errors = []
    for month in _months(time.time()):
        url = base.format(kind=kind, month=month)
        status, body, err = zn_get(url, timeout=120)
        if status == 200 and body:
            try:
                return gzip.decompress(body), 'DB-IP Lite %s' % month
            except (OSError, EOFError) as exc:
                errors.append('%s: %s' % (url, exc))
                continue
        errors.append('%s: %s' % (url, err or 'HTTP %s' % status))
    raise ZnFatal('Cannot download the DB-IP %s database (%s)' % (kind, '; '.join(errors)))

def _fetch_maxmind(edition, key):
    base = os.environ.get('CF2L_MAXMIND_URL') or MAXMIND_URL
    url = base.format(edition=edition, key=urllib.parse.quote(key, safe=''))
    status, body, err = zn_get(url, timeout=120)
    if status in (401, 403):
        raise ZnFatal('MaxMind refused the license key (HTTP %s); set another with: '
                      'cloudflared2logs geoip -K KEY, or use DB-IP: cloudflared2logs geoip -K none'
                      % status)
    if status != 200 or not body:
        raise ZnFatal('Cannot download %s from MaxMind (%s)' % (edition, err or 'HTTP %s' % status))
    try:
        with tarfile.open(fileobj=io.BytesIO(body), mode='r:gz') as tar:
            for member in tar:
                if member.isfile() and member.name.endswith('.mmdb'):
                    return tar.extractfile(member).read(), 'MaxMind %s' % edition
    except (tarfile.TarError, OSError, EOFError) as exc:
        raise ZnFatal('Bad download of %s from MaxMind: %s' % (edition, exc))
    raise ZnFatal('No .mmdb file in the %s download' % edition)

def db_update(home):
    """Download the IP databases into HOME/geoip. Returns a description."""
    key = read_maxmind_key(home)
    ZN_SECRETS.append(key)   # it is in the download URL
    d = os.path.join(home, 'geoip')
    os.makedirs(d, exist_ok=True)
    got = []
    for kind, edition in DB_KINDS:
        data, source = _fetch_maxmind(edition, key) if key else _fetch_dbip(kind)
        path = os.path.join(d, kind + '.mmdb')
        tmp = path + '.tmp'
        with open(tmp, 'wb') as fh:
            fh.write(data)
        try:
            Mmdb(tmp).close()   # must be readable before it replaces the old one
        except (MmdbError, OSError, IndexError, struct.error) as exc:
            os.unlink(tmp)
            raise ZnFatal('The downloaded %s database is not usable: %s' % (kind, exc))
        os.chmod(tmp, 0o644)
        os.rename(tmp, path)
        got.append(source)
    zn_write_json(os.path.join(d, 'source.json'), {'source': got[0], 'time': int(time.time())})
    os.chmod(os.path.join(d, 'source.json'), 0o644)
    return got[0]

def db_age(home):
    """Seconds since the databases were downloaded, or None if missing."""
    d = os.path.join(home, 'geoip')
    try:
        return time.time() - min(os.stat(os.path.join(d, k + '.mmdb')).st_mtime for k, _ in DB_KINDS)
    except OSError:
        return None

def db_source(home):
    info = zn_read_json(os.path.join(home, 'geoip', 'source.json')) or {}
    return info.get('source') or ''

# ---- lookups

class Geo:
    def __init__(self, home, stop=None):
        self.home = home
        self.url = os.environ.get('CF2L_GEO_URL') or GEO_URL
        self.cache_path = os.path.join(home, 'state', 'geo-cache.json')
        self.cache = {}
        self.dirty = False
        self.gap = float(os.environ.get('CF2L_GEO_GAP') or GEO_GAP)   # tests shorten it
        self.last_call = -self.gap
        self.dbs = {}
        self.db_loaded = None
        self.lock = threading.Lock()
        self.updating = False
        self.next_check = 0.0
        self.stop = stop
        self._load_cache()
        self._open_dbs()

    # ifconfig.co answers, on disk

    def _load_cache(self):
        data = zn_read_json(self.cache_path)
        if not isinstance(data, dict):
            return
        now = time.time()
        for ip, e in data.items():
            if isinstance(e, dict) and isinstance(e.get('d'), dict) and now - float(e.get('t') or 0) < GEO_KEEP:
                self.cache[ip] = e

    def save(self):
        if not self.dirty:
            return
        if len(self.cache) > GEO_CACHE_MAX:
            keep = sorted(self.cache.items(), key=lambda kv: kv[1].get('t') or 0)[-GEO_CACHE_MAX:]
            self.cache = dict(keep)
        try:
            os.makedirs(os.path.dirname(self.cache_path), exist_ok=True)
            zn_write_json(self.cache_path, self.cache)
            self.dirty = False
        except OSError as exc:
            log_warn('Cannot save the IP cache %s: %s' % (self.cache_path, exc))

    # local database

    def _open_dbs(self):
        dbs = {}
        for kind, _ in DB_KINDS:
            path = os.path.join(self.home, 'geoip', kind + '.mmdb')
            try:
                dbs[kind] = Mmdb(path)
            except FileNotFoundError:
                pass
            except (MmdbError, OSError, IndexError, struct.error) as exc:
                log_warn('Cannot use the IP database %s: %s' % (path, exc))
        with self.lock:
            old, self.dbs = self.dbs, dbs
            self.db_loaded = time.time()
        for db in old.values():
            db.close()
        if not dbs:
            log_warn('No local IP database yet, run: cloudflared2logs geoip')

    def maybe_refresh(self):
        """Download a new database in the background when it is a month old."""
        now = time.monotonic()
        if self.updating or now < self.next_check:
            return
        self.next_check = now + DB_CHECK_EVERY
        age = db_age(self.home)
        if age is not None and age < DB_MAX_AGE:
            return

        def work():
            try:
                log('Updated the IP database: %s' % db_update(self.home))
                self._open_dbs()
            except (ZnFatal, OSError) as exc:
                log_warn('IP database update failed, keeping the current one: %s' % exc)
            finally:
                self.updating = False

        self.updating = True
        threading.Thread(target=work, daemon=True).start()

    def _from_db(self, ip):
        info = geo_empty()
        with self.lock:
            dbs = dict(self.dbs)
        try:
            c = dbs['country'].lookup(ip) if 'country' in dbs else None
            a = dbs['asn'].lookup(ip) if 'asn' in dbs else None
        except (ValueError, IndexError, struct.error, MmdbError):
            return info
        if isinstance(c, dict):
            country = c.get('country') or c.get('registered_country') or {}
            info['country_iso'] = str(country.get('iso_code') or '')
            info['country'] = str((country.get('names') or {}).get('en') or '')
        if isinstance(a, dict):
            if a.get('autonomous_system_number'):
                info['asn'] = str(a['autonomous_system_number'])
            info['asn_org'] = str(a.get('autonomous_system_organization') or '')
        if info['country_iso'] or info['asn']:
            info['source'] = 'db'
        return info

    def _from_web(self, ip):
        q = urllib.parse.urlencode({'ip': ip})
        status, body, err = zn_get('%s?%s' % (self.url, q), timeout=GEO_TIMEOUT, max_bytes=65536,
                                   headers={'Accept': 'application/json'})
        if status != 200:
            return None
        try:
            d = json.loads(body.decode('utf-8', 'replace'))
        except ValueError:
            return None
        if not isinstance(d, dict) or not (d.get('country_iso') or d.get('asn')):
            return None
        return {
            'country_iso': str(d.get('country_iso') or ''),
            'country': str(d.get('country') or ''),
            'asn': re.sub(r'(?i)^as', '', str(d.get('asn') or '')),
            'asn_org': str(d.get('asn_org') or ''),
            'region': str(d.get('region_name') or ''),
            'source': 'web',
        }

    def lookup(self, ip):
        if not is_public_ip(ip):
            return geo_empty()
        hit = self.cache.get(ip)
        if hit is not None:
            return hit['d']
        now = time.monotonic()
        if now - self.last_call >= self.gap:
            self.last_call = now
            info = self._from_web(ip)
            if info is not None:
                self.cache[ip] = {'t': int(time.time()), 'd': info}
                self.dirty = True
                return info
        return self._from_db(ip)


# cloudflared2logs: turn `cloudflared tail` HTTP events into readable,
# geo-enriched request logs.
#
# Run by the shell part of cloudflared2logs (never by hand):
#   python3 - run          tail the tunnel and print (cloudflared2logs -x)
#   python3 - check        validate settings and exit (cloudflared2logs add)
#   python3 - geoip        download the IP databases now
#   python3 - geoip-auto   download them if missing or a month old
#   python3 - geoip-info   print where they came from and their age
# Environment: CF2L_HOME (conf/, state/, geoip/ live here), CF2L_CONF (a
# config written by `add`) or CF2L_TUNNEL, CF2L_EXCLUDE, CF2L_STATIC;
# CF2L_OUT (append the log to this file, else stdout); CF2L_NAME (lock).

STATIC_PATTERN = re.compile(
    r'\.(png|jpe?g|gif|webp|svg|ico|bmp|avif|woff2?|ttf|eot|otf|css|js|mjs|map|'
    r'mp3|mp4|wav|ogg|pdf|webmanifest)($|[?&])', re.I)
HTTP_METHODS = {'GET', 'POST', 'PUT', 'DELETE', 'PATCH', 'HEAD', 'OPTIONS', 'CONNECT', 'TRACE'}
PENDING_MAX = 120     # seconds to wait for a response before logging without it
SAVE_EVERY = 60       # seconds between IP cache saves
CONF_KEYS = ('tunnel', 'exclude', 'static')

def read_conf(path):
    conf = {}
    try:
        with open(path, 'r', encoding='utf-8') as fh:
            for line in fh:
                line = line.rstrip('\r\n')
                if line and not line.startswith('#') and '=' in line:
                    k, v = line.split('=', 1)
                    if k in CONF_KEYS:
                        conf[k] = v
    except OSError as exc:
        raise ZnFatal('Cannot read %s: %s' % (path, exc))
    return conf

def load_settings():
    env = os.environ
    if env.get('CF2L_CONF'):
        conf = read_conf(env['CF2L_CONF'])
    else:
        conf = {k: env.get('CF2L_' + k.upper(), '') for k in CONF_KEYS}
    s = {
        'tunnel': conf.get('tunnel', ''),
        'excludes': [],
        'home': env.get('CF2L_HOME') or '.',
        'out': env.get('CF2L_OUT') or '',
        'name': env.get('CF2L_NAME') or '',
    }
    if not s['tunnel']:
        raise ZnFatal('Missing setting: tunnel')
    if conf.get('exclude'):
        try:
            s['excludes'].append(re.compile(conf['exclude']))
        except re.error as exc:
            raise ZnFatal('Invalid exclude pattern %r: %s' % (conf['exclude'], exc))
    if conf.get('static') == 'yes':
        s['excludes'].append(STATIC_PATTERN)
    return s

# ---- formatting

def country_flag(iso2):
    if not iso2 or len(iso2) != 2 or not iso2.isalpha():
        return '\U0001F3F3\ufe0f'
    return ''.join(chr(ord(c) + 0x1F1E6 - ord('A')) for c in iso2.upper())

TIME_RE = re.compile(r'(\d{4}-\d\d-\d\d)[T ](\d\d:\d\d:\d\d)(?:\.\d+)?(Z|[+-]\d\d:?\d\d)?')

def format_time(text):
    """cloudflared's RFC 3339 time (nanoseconds, Z) -> local
    '2026-08-06 21:27:05 UTC+7'. Python 3.7's fromisoformat can't parse it."""
    m = TIME_RE.match(text or '')
    if m:
        tz = m.group(3) or 'Z'
        off = 0
        if tz != 'Z':
            tz = tz.replace(':', '')
            off = (1 if tz[0] == '+' else -1) * (int(tz[1:3]) * 3600 + int(tz[3:5]) * 60)
        try:
            epoch = calendar.timegm(time.strptime(m.group(1) + ' ' + m.group(2),
                                                  '%Y-%m-%d %H:%M:%S')) - off
        except (ValueError, OverflowError):
            epoch = time.time()
    else:
        epoch = time.time()
    lt = time.localtime(epoch)
    hours = lt.tm_gmtoff / 3600.0
    return '%s UTC%s' % (time.strftime('%Y-%m-%d %H:%M:%S', lt),
                         ('%+d' % hours) if hours == int(hours) else ('%+g' % hours))

def header(fields, name):
    headers = fields.get('headers') if isinstance(fields.get('headers'), dict) else {}
    for k, v in headers.items():
        if k.lower() == name.lower():
            if isinstance(v, list):
                return str(v[0]) if v else None
            return str(v)
    return None

def request_url(req):
    # fields.path has no query string; the message line "GET /p?q=1 HTTP/1.1"
    # does, and excludes must see it (e.g. /_next/image?url=/x.png).
    parts = (req.get('message') or '').split(' ')
    if len(parts) >= 2:
        return parts[1]
    return str((req.get('fields') or {}).get('path') or '')

def format_entry(geo, req, status, when):
    fields = req.get('fields') if isinstance(req.get('fields'), dict) else {}
    method = (req.get('message') or '').split(' ', 1)[0]
    path = fields.get('path') or '/'
    host = fields.get('host') or '-'
    ip = header(fields, 'Cf-Connecting-Ip') or '-'
    g = geo.lookup(ip) if ip != '-' else geo_empty()
    if not g.get('country_iso'):
        cc = (header(fields, 'Cf-Ipcountry') or '').upper()
        if len(cc) == 2 and cc.isalpha() and cc not in ('XX', 'T1'):
            g = dict(g, country_iso=cc)   # Cloudflare's own idea of the country
    org = g.get('asn_org') or ''
    region = g.get('region') or ''
    return '\n'.join([
        '%s %s -> %s | %s' % (method, path, status, host),
        '%s [%s] %s%s' % (country_flag(g.get('country_iso')), g.get('country_iso') or '?',
                          org, (' | ' + region) if region else ''),
        'IP: %s ASN: %s' % (ip, g.get('asn') or ''),
        'UA: %s' % format_ua(header(fields, 'User-Agent')),
        'Ref: %s' % (header(fields, 'Referer') or '-'),
        format_time(when),
    ]) + '\n'

# ---- output

class Out:
    """stdout, or a log file that is reopened when logrotate moves it."""

    def __init__(self, path):
        self.path = path
        self.fh = None
        self.ino = None

    def _open(self):
        os.makedirs(os.path.dirname(self.path) or '.', exist_ok=True)
        fd = os.open(self.path, os.O_WRONLY | os.O_APPEND | os.O_CREAT, 0o640)
        self.fh = os.fdopen(fd, 'a', encoding='utf-8')
        self.ino = os.fstat(fd).st_ino

    def write(self, text):
        if not self.path:
            sys.stdout.write(text)
            sys.stdout.flush()
            return
        try:
            moved = os.stat(self.path).st_ino != self.ino
        except OSError:
            moved = True
        if self.fh is None or moved:
            if self.fh is not None:
                self.fh.close()
            self._open()
        self.fh.write(text)
        self.fh.flush()

# ---- cloudflared tail

class Tail:
    """Runs `cloudflared tail` and restarts it when it exits."""

    def __init__(self, tunnel, lines):
        self.tunnel = tunnel
        self.lines = lines     # queue.Queue of stdout lines
        self.proc = None
        self.err = []
        self.backoff = 1
        self.next_start = 0.0
        self.started_at = 0.0

    def _pump_out(self, proc):
        for line in proc.stdout:
            self.lines.put(line)

    def _pump_err(self, proc):
        for line in proc.stderr:
            line = line.strip()
            if line:
                self.err = (self.err + [line])[-5:]

    def check(self):
        """Start or restart cloudflared tail when needed."""
        if self.proc is not None:
            if self.proc.poll() is None:
                if time.monotonic() - self.started_at > 60:
                    self.backoff = 1
                return
            why = ' / '.join(self.err[-2:]) or 'no message'
            log_warn('cloudflared tail exited (code %s: %s), restarting in %ds'
                     % (self.proc.returncode, why, self.backoff))
            self.proc = None
            self.next_start = time.monotonic() + self.backoff
            self.backoff = min(self.backoff * 2, 60)
            return
        if time.monotonic() < self.next_start:
            return
        self.err = []
        try:
            self.proc = subprocess.Popen(
                ['cloudflared', 'tail', '--output=json', '--event', 'http', self.tunnel],
                stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                universal_newlines=True, bufsize=1)
        except OSError as exc:
            log_error('Cannot run cloudflared: %s' % exc)
            self.next_start = time.monotonic() + self.backoff
            self.backoff = min(self.backoff * 2, 60)
            return
        self.started_at = time.monotonic()
        log('Tailing tunnel %s' % self.tunnel)
        for fn in (self._pump_out, self._pump_err):
            threading.Thread(target=fn, args=(self.proc,), daemon=True).start()

    def stop(self):
        if self.proc is not None and self.proc.poll() is None:
            self.proc.terminate()
            try:
                self.proc.wait(5)
            except subprocess.TimeoutExpired:
                self.proc.kill()

def classify(e):
    if not isinstance(e, dict) or e.get('event') != 'http':
        return None
    first = (e.get('message') or '').split(' ', 1)[0]
    if first.upper() in HTTP_METHODS:
        return 'request'
    if first.isdigit():
        return 'response'
    if e.get('level') == 'error':
        return 'error'
    return None

class Pairs:
    """Matches each request with its response. By the Cloudflare ray id when
    the response has one (fields.cfRay); otherwise in arrival order among
    requests on the same tunnel connection to the same origin service, as
    cloudflared (2026.10 included) sends responses without a ray id. A
    response always comes back on its request's connection and origin."""

    def __init__(self):
        self.max_wait = float(os.environ.get('CF2L_PENDING_MAX') or PENDING_MAX)  # tests shorten it
        self.lanes = {}     # (connIndex, originService, ingressRule) -> [[event, time, ray]]
        self.by_ray = {}    # ray -> the same item

    @staticmethod
    def _lane(f):
        return (str(f.get('connIndex')), str(f.get('originService')), str(f.get('ingressRule')))

    @staticmethod
    def _ray(e):
        f = e.get('fields') or {}
        return f.get('cfRay') or header(f, 'Cf-Ray') or ''

    def request(self, e):
        f = e.get('fields') or {}
        item = [e, time.monotonic(), self._ray(e)]
        self.lanes.setdefault(self._lane(f), []).append(item)
        if item[2]:
            self.by_ray[item[2]] = item

    def _take(self, item):
        lane = self.lanes.get(self._lane(item[0].get('fields') or {}))
        if lane is not None and item in lane:
            lane.remove(item)
        if item[2]:
            self.by_ray.pop(item[2], None)
        return item[0]

    def answer(self, e):
        f = e.get('fields') or {}
        ray = f.get('cfRay')
        if ray and ray in self.by_ray:
            return self._take(self.by_ray[ray])
        lane = self.lanes.get(self._lane(f))
        if lane:
            return self._take(lane[0])
        return None

    def expired(self, force=False):
        now = time.monotonic()
        out = []
        for lane in list(self.lanes.values()):
            while lane and (force or now - lane[0][1] > self.max_wait):
                out.append(self._take(lane[0]))
        self.lanes = {k: v for k, v in self.lanes.items() if v}
        return out

def run(s):
    stop = ZnStop()
    lock = None
    if s['name']:
        os.makedirs(os.path.join(s['home'], 'state'), exist_ok=True)
        lock = zn_lock(os.path.join(s['home'], 'state', s['name'] + '.lock'))
        if lock is None:
            raise ZnFatal('cloudflared2logs %s is already running (is the service running? '
                          'see: cloudflared2logs ls)' % s['name'])
    geo = Geo(s['home'])
    out = Out(s['out'])
    lines = queue.Queue()
    tail = Tail(s['tunnel'], lines)
    pairs = Pairs()
    if s['out']:
        log('Writing to %s' % s['out'])
    last_save = time.monotonic()

    def emit(req, status, when):
        if any(p.search(request_url(req)) for p in s['excludes']):
            return
        try:
            out.write(format_entry(geo, req, status, when))
        except OSError as exc:
            log_error('Cannot write %s: %s' % (s['out'] or 'output', exc))

    while not stop.requested:
        tail.check()
        geo.maybe_refresh()
        try:
            line = lines.get(timeout=1)
        except queue.Empty:
            line = None
        if line:
            try:
                e = json.loads(line)
            except ValueError:
                e = None
            kind = classify(e)
            fields = e.get('fields') if isinstance(e, dict) and isinstance(e.get('fields'), dict) else {}
            if kind == 'request' and not fields.get('lbProbe'):
                pairs.request(e)
            elif kind in ('response', 'error'):
                req = pairs.answer(e)
                if req is not None:
                    status = (e.get('message') or '').split(' ', 1)[0] if kind == 'response' \
                        else 'error (%s)' % (fields.get('error') or e.get('message') or 'origin')
                    emit(req, status, e.get('time') or req.get('time'))
        for req in pairs.expired():
            emit(req, 'no response', req.get('time'))
        if time.monotonic() - last_save >= SAVE_EVERY:
            geo.save()
            last_save = time.monotonic()

    tail.stop()
    for req in pairs.expired(force=True):
        emit(req, 'no response', req.get('time'))
    geo.save()
    log('Stopped')
    return 0

def main(argv):
    mode = argv[0] if argv else ''
    home = os.environ.get('CF2L_HOME') or '.'
    try:
        if mode == 'check':
            load_settings()
            return 0
        if mode == 'run':
            return run(load_settings())
        if mode == 'geoip':
            log('Downloading the IP database (%s)' % (
                'MaxMind GeoLite2' if read_maxmind_key(home) else 'DB-IP Lite'))
            log('IP database ready: %s' % db_update(home))
            return 0
        if mode == 'geoip-auto':
            age = db_age(home)
            if age is None or age >= DB_MAX_AGE:
                log('IP database ready: %s' % db_update(home))
            return 0
        if mode == 'geoip-info':
            age = db_age(home)
            if age is None:
                print('none (run: cloudflared2logs geoip)')
            else:
                print('%s, downloaded %d days ago' % (db_source(home) or 'unknown', age // 86400))
            return 0
        log_error('usage: cloudflared2logs.py run|check|geoip|geoip-auto|geoip-info')
        return 2
    except ZnFatal as exc:
        log_error(exc)
        return 1

if __name__ == '__main__':
    sys.exit(main(sys.argv[1:]))
ZN_PY_EOF
}

# cloudflared2logs: readable, geo-enriched request logs of a running
# Cloudflare tunnel, as a systemd service per tunnel. The work is done by
# the embedded Python part (zn_py_exec); this is the command line around it.

MARKER='# cloudflared2logs: managed'
NL='
'

show_help() {
  cat <<EOF
Usage: $TOOL_NAME add NAME -t TUNNEL [-e PATTERN] [-s] [-y]
       $TOOL_NAME ls
       $TOOL_NAME rm NAME
       $TOOL_NAME -x NAME
       $TOOL_NAME -x -t TUNNEL [-e PATTERN] [-s]
       $TOOL_NAME geoip [-K KEY]

Log every HTTP request through a Cloudflare tunnel with the client's
country, network, browser and referrer. The tunnel must already be running
(cloudflared tunnel run), and cloudflared must be logged in
(cloudflared tunnel login) for the user who runs $TOOL_NAME.

Commands:
  add NAME      Create (or replace) and start service cloudflared2logs@NAME,
                writing to $(log_dir)/NAME.log
  ls            List services and their state
  rm NAME       Stop and remove service cloudflared2logs@NAME (its log is kept)
  -x NAME       Run service NAME in the foreground (stop the service first)
  -x            Print the requests of TUNNEL here (Ctrl-C to stop)
  geoip         Download the local IP database now (done at install, then
                monthly by the services)

Settings:
  -t TUNNEL     Tunnel id (see: cloudflared tunnel list)
  -e PATTERN    Skip requests whose URL (path and query) matches this
                regular expression (Python re), e.g. '^/health'
  -s            Skip static files: images, fonts, css, js, media
  -y            Replace an existing NAME without asking
  -K KEY        Use MaxMind GeoLite2 with this license key (saved; '-K -'
                reads it from stdin) instead of DB-IP Lite; '-K none' goes
                back to DB-IP Lite

Each client IP is looked up at ifconfig.co (at most once a minute, answers
kept 30 days); otherwise in the local database. Needs python3 (3.7+).
As root, services are system services and logs are rotated weekly; as
another user, they are user services (systemctl --user).

NAME may contain letters, digits, '_' and '-'.

Options:
$(zn_help_common)

Examples:
  $TOOL_NAME -x -t 6ff42ae2-765d-4adf-8112-31c55c1551ef -s
  $TOOL_NAME add web -t 6ff42ae2-765d-4adf-8112-31c55c1551ef -s -e '^/health'
  $TOOL_NAME ls
  $TOOL_NAME rm web
  $TOOL_NAME geoip -K - <maxmind-license-key.txt
EOF
}

self_path() {
  readlink -f "$0" 2>/dev/null || printf '%s\n' "$0"
}

is_installed_copy() {
  _self=$(self_path)
  [ "$_self" = "${_self%/bin/*}/bin/$TOOL_NAME" ]
}

# Settings, state and IP database belong to whoever runs cloudflared2logs
# (root: /opt/cloudflared2logs, others: ~/.local/cloudflared2logs).
home_dir() { zn_default_prefix; }
conf_dir() { printf '%s/conf\n' "$(home_dir)"; }

log_dir() {
  if is_root; then printf '/var/log/cloudflared2logs\n'; else printf '%s/logs\n' "$(home_dir)"; fi
}

LOGROTATE=/etc/logrotate.d/cloudflared2logs

unit_dir() {
  if is_root; then
    printf '/etc/systemd/system\n'
  else
    printf '%s/systemd/user\n' "${XDG_CONFIG_HOME:-$HOME/.config}"
  fi
}

sctl() {
  if is_root; then systemctl "$@"; else systemctl --user "$@"; fi
}

scope_hint() {
  if is_root; then printf 'journalctl -u cloudflared2logs@%s\n' "$1"; else printf 'journalctl --user -u cloudflared2logs@%s\n' "$1"; fi
}

validate_name() {
  case $1 in
    ''|*[!A-Za-z0-9_-]*) die "Invalid NAME (letters, digits, '_' and '-' only): '$1'" ;;
  esac
}

require_systemd() {
  command -v systemctl >/dev/null 2>&1 || die "systemctl not found: services need systemd (use -x to run in the foreground)"
  if is_root; then
    [ -d /run/systemd/system ] || die "systemd is not running here: services need systemd (use -x to run in the foreground)"
  else
    systemctl --user show-environment >/dev/null 2>&1 \
      || die "No systemd user session (log in directly or over ssh, not with su; or add it as root)"
  fi
}

py_env() {
  CF2L_HOME=$(home_dir)
  export CF2L_HOME
}

# parse_settings add|x ARGS...: sets TUNNEL EXCLUDE STATIC ASSUME_YES.
parse_settings() {
  allow_y=$1
  shift
  TUNNEL='' EXCLUDE='' STATIC=no ASSUME_YES=''
  while [ $# -gt 0 ]; do
    case $1 in
      -t|-e)
        [ $# -ge 2 ] || die "$1 needs a value"
        if [ "$1" = -t ]; then TUNNEL=$2; else EXCLUDE=$2; fi
        shift 2
        ;;
      -s) STATIC=yes; shift ;;
      -y)
        [ "$allow_y" = add ] || die "-y only applies to add"
        ASSUME_YES=1
        shift
        ;;
      *) die "Unknown option: $1 (see $TOOL_NAME -h)" ;;
    esac
  done
  [ -n "$TUNNEL" ] || die "-t TUNNEL is required (see: cloudflared tunnel list)"
  case $TUNNEL in
    -*|*[!A-Za-z0-9_.-]*) die "Invalid tunnel id: $TUNNEL" ;;
  esac
  case $EXCLUDE in *"$NL"*) die "-e can't contain line breaks" ;; esac

  zn_require_python
  (settings_env && zn_py_exec check) || exit 1
}

settings_env() {
  py_env
  CF2L_TUNNEL=$TUNNEL CF2L_EXCLUDE=$EXCLUDE CF2L_STATIC=$STATIC
  export CF2L_TUNNEL CF2L_EXCLUDE CF2L_STATIC
  unset CF2L_CONF CF2L_OUT CF2L_NAME
}

require_cloudflared() {
  command -v cloudflared >/dev/null 2>&1 \
    || die "cloudflared not found (install it: https://developers.cloudflare.com/cloudflare-one/connections/connect-networks/downloads/)"
}

# `cloudflared tail` needs this user's cloudflared login (cert.pem). Asking
# for a tail token checks it, and the tunnel id, without streaming.
check_tunnel_access() {
  if command -v timeout >/dev/null 2>&1; then
    _out=$(timeout 60 cloudflared tail token "$1" 2>&1 >/dev/null) && return 0
  else
    _out=$(cloudflared tail token "$1" 2>&1 >/dev/null) && return 0
  fi
  _out=$(printf '%s\n' "$_out" | tail -n 3)
  die "cloudflared can't read the logs of tunnel $1 as $(id -un). Check the tunnel id (cloudflared tunnel list) and log in: cloudflared tunnel login${NL}${_out}"
}

# conf_get FILE KEY
conf_get() {
  sed -n "s/^$2=//p" "$1" | head -n 1
}

is_ours() {
  [ -f "$1" ] && grep -qx "$MARKER" "$1" 2>/dev/null
}

confirm_replace() {
  [ -z "$ASSUME_YES" ] || return 0
  [ -t 0 ] || die "cloudflared2logs@$1 already exists; use -y to replace it"
  printf 'cloudflared2logs@%s already exists. Replace it? [y/N] ' "$1" >&2
  read -r _ans || _ans=
  case $_ans in y|Y|yes|YES) ;; *) die "Aborted" ;; esac
}

write_logrotate() {
  { is_root && [ -d /etc/logrotate.d ]; } || return 0
  cat >"$LOGROTATE.new" <<EOF || return 0
# Managed by cloudflared2logs (removed with its last service).
/var/log/cloudflared2logs/*.log {
    weekly
    rotate 8
    compress
    delaycompress
    missingok
    notifempty
}
EOF
  chmod 644 "$LOGROTATE.new" && mv -f "$LOGROTATE.new" "$LOGROTATE"
}

cmd_add() {
  NAME=$1
  validate_name "$NAME"
  shift
  parse_settings add "$@"
  require_systemd
  require_cloudflared
  is_installed_copy || die "Services must run an installed $TOOL_NAME, not $(self_path) (install it first, see $TOOL_NAME -h)"
  _self=$(self_path)
  case $_self in
    *[!A-Za-z0-9/_.,:@+=~-]*) die "Can't run from $_self in a systemd unit (spaces or special characters in the path)" ;;
  esac
  check_tunnel_access "$TUNNEL"

  _conf_dir=$(conf_dir)
  _conf=$_conf_dir/$NAME
  _unit_dir=$(unit_dir)
  _unit=$_unit_dir/cloudflared2logs@$NAME.service
  _log_dir=$(log_dir)
  [ -e "$_conf" ] && confirm_replace "$NAME"

  mkdir -p "$_conf_dir" "$(home_dir)/state" "$_unit_dir" "$_log_dir" || die "Could not create $_conf_dir or $_log_dir"
  chmod 700 "$_conf_dir" "$(home_dir)/state" || die "Could not set permissions on $_conf_dir"
  # Logs hold client IPs: not for everyone.
  chmod 750 "$_log_dir" || die "Could not set permissions on $_log_dir"
  (
    umask 077
    {
      printf '%s\n' "$MARKER"
      printf '# Do not edit by hand, use: %s add %s ...\n' "$TOOL_NAME" "$NAME"
      printf 'tunnel=%s\nexclude=%s\nstatic=%s\n' "$TUNNEL" "$EXCLUDE" "$STATIC"
    } >"$_conf.new" && mv -f "$_conf.new" "$_conf"
  ) || die "Could not write $_conf"

  if is_root; then
    _after="After=network-online.target${NL}Wants=network-online.target"
    _wanted=multi-user.target
  else
    _after=
    _wanted=default.target
  fi
  cat >"$_unit.new" <<EOF || die "Could not write $_unit"
# Managed by cloudflared2logs. Do not edit by hand; use: $TOOL_NAME add $NAME ...
[Unit]
Description=cloudflared2logs ($NAME): requests of tunnel $TUNNEL
$_after
StartLimitIntervalSec=0

[Service]
Type=simple
ExecStart=$_self -x $NAME
Restart=on-failure
RestartSec=10

[Install]
WantedBy=$_wanted
EOF
  { chmod 644 "$_unit.new" && mv -f "$_unit.new" "$_unit"; } || die "Could not write $_unit"
  write_logrotate

  sctl daemon-reload || die "systemctl daemon-reload failed"
  sctl enable -q "cloudflared2logs@$NAME.service" || die "Could not enable cloudflared2logs@$NAME"
  sctl restart "cloudflared2logs@$NAME.service" || die "Could not start cloudflared2logs@$NAME (see: $(scope_hint "$NAME"))"
  sleep 1
  sctl is-active -q "cloudflared2logs@$NAME.service" || die "cloudflared2logs@$NAME stopped right after starting, see: $(scope_hint "$NAME")"
  log "Started cloudflared2logs@$NAME for tunnel $TUNNEL"
  log "Requests: $_log_dir/$NAME.log"

  if ! is_root; then
    _linger=$(loginctl show-user "$(id -un)" -p Linger --value 2>/dev/null || true)
    if [ "$_linger" != yes ]; then
      log_warn "User services stop when you log out and don't start at boot. To keep cloudflared2logs@$NAME running:"
      log_warn "  sudo loginctl enable-linger $(id -un)"
    fi
  fi
}

# Prints "NAME<TAB>CONF" for every configured service.
list_instances() {
  for _f in "$(conf_dir)"/*; do
    is_ours "$_f" || continue
    printf '%s\t%s\n' "${_f##*/}" "$_f"
  done
}

cmd_ls() {
  [ $# -eq 0 ] || die "ls takes no arguments"
  _ld=$(log_dir)
  list_instances | while IFS="$(printf '\t')" read -r _name _file; do
    _state=-
    if command -v systemctl >/dev/null 2>&1; then
      _state=$(sctl is-active "cloudflared2logs@$_name.service" 2>/dev/null) || true
      [ -n "$_state" ] || _state=unknown
    fi
    printf '%s\t%s\t%s\t%s\n' "$_name" "$(conf_get "$_file" tunnel)" "$_ld/$_name.log" "$_state"
  done | awk -F '\t' '
    { for (i = 1; i <= 4; i++) { c[NR, i] = $i; if (length($i) > w[i]) w[i] = length($i) } }
    END {
      if (NR == 0) { print "No cloudflared2logs services"; exit }
      split("NAME TUNNEL LOG STATE", h, " ")
      for (i = 1; i <= 4; i++) if (length(h[i]) > w[i]) w[i] = length(h[i])
      fmt = "%-" w[1] "s  %-" w[2] "s  %-" w[3] "s  %s\n"
      printf fmt, h[1], h[2], h[3], h[4]
      for (r = 1; r <= NR; r++) printf fmt, c[r, 1], c[r, 2], c[r, 3], c[r, 4]
    }'
  zn_require_python
  py_env
  printf 'IP database: %s\n' "$(zn_py_exec geoip-info 2>/dev/null || echo unknown)"
}

cmd_rm() {
  [ $# -eq 1 ] || die "Usage: $TOOL_NAME rm NAME"
  validate_name "$1"
  _conf=$(conf_dir)/$1
  is_ours "$_conf" || die "No cloudflared2logs service named '$1' (see: $TOOL_NAME ls)"

  if command -v systemctl >/dev/null 2>&1; then
    sctl disable -q --now "cloudflared2logs@$1.service" 2>/dev/null || true
  fi
  rm -f "$(unit_dir)/cloudflared2logs@$1.service" "$_conf" "$(home_dir)/state/$1.lock" \
    || die "Could not remove cloudflared2logs@$1"
  if command -v systemctl >/dev/null 2>&1; then
    sctl daemon-reload 2>/dev/null || true
    sctl reset-failed "cloudflared2logs@$1.service" 2>/dev/null || true
  fi
  if is_root && [ -z "$(list_instances)" ]; then
    rm -f "$LOGROTATE"
  fi
  log "Stopped and removed cloudflared2logs@$1"
  [ -f "$(log_dir)/$1.log" ] && log "Kept its log: $(log_dir)/$1.log"
  return 0
}

cmd_exec() {
  require_cloudflared
  if [ $# -ge 1 ] && [ "${1#-}" = "$1" ]; then
    [ $# -eq 1 ] || die "-x NAME takes no settings (they come from: $TOOL_NAME add $1 ...)"
    validate_name "$1"
    _conf=$(conf_dir)/$1
    is_ours "$_conf" || die "No cloudflared2logs service named '$1' (see: $TOOL_NAME ls)"
    zn_require_python
    py_env
    CF2L_CONF=$_conf CF2L_NAME=$1 CF2L_OUT=$(log_dir)/$1.log
    export CF2L_CONF CF2L_NAME CF2L_OUT
    zn_py_exec run
  fi
  parse_settings x "$@"
  settings_env
  zn_py_exec run
}

cmd_geoip() {
  _key=''
  _set=''
  while [ $# -gt 0 ]; do
    case $1 in
      -K)
        [ $# -ge 2 ] || die "-K needs a value"
        _key=$2 _set=1
        shift 2
        ;;
      *) die "Unknown option: $1 (see $TOOL_NAME -h)" ;;
    esac
  done
  if [ "$_key" = - ]; then
    IFS= read -r _key || [ -n "$_key" ] || die "-K -: no key on stdin"
  fi
  _key=$(printf '%s' "$_key" | tr -d ' \r\t')
  zn_require_python
  py_env
  if [ -z "$_set" ]; then
    zn_py_exec geoip
  fi
  use_key "$_key" geoip || die "The IP database was not changed (the previous setting is kept)"
}

# use_key KEY|none MODE: save KEY and download with it (zn_py_exec MODE);
# if that fails, put the previous key back. A refused key is never kept.
use_key() {
  _kf=$(conf_dir)/maxmind.key
  _old=$(cat "$_kf" 2>/dev/null || true)
  save_maxmind_key "$1"
  (zn_py_exec "$2") && return 0
  if [ -n "$_old" ]; then
    (umask 077 && printf '%s\n' "$_old" >"$_kf") || true
  else
    rm -f "$_kf"
  fi
  return 1
}

# save_maxmind_key KEY|none
save_maxmind_key() {
  _kf=$(conf_dir)/maxmind.key
  if [ "$1" = none ] || [ -z "$1" ]; then
    rm -f "$_kf"
    log "Using DB-IP Lite (no MaxMind license key)"
    return 0
  fi
  case $1 in *[!A-Za-z0-9_]*) die "Invalid MaxMind license key" ;; esac
  { mkdir -p "$(conf_dir)" && chmod 700 "$(conf_dir)"; } || die "Could not create $(conf_dir)"
  (umask 077 && printf '%s\n' "$1" >"$_kf") || die "Could not write $_kf"
  log "Using MaxMind GeoLite2 (license key in $_kf)"
}

# Install: get the IP database now, so the first requests have countries.
# A failure here must not fail the install: services retry daily.
tool_post_install() {
  if ! command -v python3 >/dev/null 2>&1; then
    log_warn "$TOOL_NAME needs python3 (3.7 or newer): install it before use"
    return 0
  fi
  py_env
  if [ -n "${MAXMIND_LICENSE_KEY:-}" ]; then
    (use_key "$MAXMIND_LICENSE_KEY" geoip) && return 0
    log_warn "MaxMind license key not used (see the error above)"
  fi
  if ! (zn_py_exec geoip-auto); then
    log_warn "Could not download the IP database now; services retry daily (or run: $TOOL_NAME geoip)"
  fi
  return 0
}

# After -U: running services still execute the old code until restarted.
tool_post_update() {
  tool_post_install
  _names=$(list_instances | cut -f1)
  [ -n "$_names" ] || return 0
  if ! command -v systemctl >/dev/null 2>&1 || ! sctl show-environment >/dev/null 2>&1; then
    if is_root; then _cmd=systemctl; else _cmd='systemctl --user'; fi
    log_warn "Running cloudflared2logs services use the old version until restarted: $_cmd restart 'cloudflared2logs@*'"
    return 0
  fi
  for _n in $_names; do
    if sctl is-active -q "cloudflared2logs@$_n.service" 2>/dev/null; then
      sctl restart "cloudflared2logs@$_n.service" || return 1
      log "Restarted cloudflared2logs@$_n"
    fi
  done
}

main() {
  zn_common_opt "$@"
  case $1 in
    add)
      shift
      [ $# -ge 1 ] || die "Usage: $TOOL_NAME add NAME -t TUNNEL [-e PATTERN] [-s]"
      cmd_add "$@"
      ;;
    ls) shift; cmd_ls "$@" ;;
    rm) shift; cmd_rm "$@" ;;
    -x) shift; cmd_exec "$@" ;;
    geoip) shift; cmd_geoip "$@" ;;
    "") show_help >&2; exit 1 ;;
    *) die "Unknown command: $1 (see $TOOL_NAME -h)" ;;
  esac
}

main "$@"
