#!/bin/sh

SCRIPT_NAME=${0##*/}
SCRIPT_BASENAME=${SCRIPT_NAME%.*}
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
WORKSPACE_DIR=$(pwd)

LOG_FILE=${LOG_FILE:-/tmp/${SCRIPT_NAME}.log}
LOG_TO_FILE=${LOG_TO_FILE:-false}

if [ -t 2 ]; then
  ESC=$(printf '\033')

  W="${ESC}[0;39m"
  R="${ESC}[1;31m"
  G="${ESC}[1;32m"
  Y="${ESC}[1;33m"
  B="${ESC}[1;34m"
  DIM="${ESC}[2m"
  C0="${ESC}[0m"
else
  W=
  R=
  G=
  Y=
  B=
  DIM=
  C0=
fi

log_format() {
  _level=$1
  shift

  _ts=$(date '+%Y-%m-%d %H:%M:%S %z')
  _msg=$_ts" - $_level : $*"

  case $_level in
    INFO)
      _print=$_msg
      _fd=1
      ;;
    WARN)
      _print=$_ts" - ${Y}WARN${C0} : $*"
      _fd=2
      ;;
    ERROR)
      _print=$_ts" - ${R}ERROR${C0} : $*"
      _fd=2
      ;;
    *)
      _print=$_msg
      _fd=1
      ;;
  esac

  printf '%b\n' "$_print" >&$_fd

  if [ "$LOG_TO_FILE" = "true" ]; then
    printf '%s\n' "$_msg" >>"$LOG_FILE"
  fi
}

log() {
  log_format INFO "$@"
}

log_warn() {
  log_format WARN "$@"
}

log_error() {
  log_format ERROR "$@"
}

require_cmd() {
  if ! command -v "$1" >/dev/null 2>&1; then
    log_error "Required command not found: $1"
    exit 1
  fi
}

require_cmd_list() {
  for cmd do
    require_cmd "$cmd"
  done
}

download() {
  _url="$1"
  _output="$2"
  _exit_on_error="${3:-0}"

  if command -v curl >/dev/null 2>&1; then
    curl -fsSL --connect-timeout 5 --max-time 30 -o "$_output" "$_url"
    _rc=$?
  elif command -v wget >/dev/null 2>&1; then
    wget -qO "$_output" --timeout=5 --tries=1 "$_url"
    _rc=$?
  else
    log_error "Neither curl nor wget is available — please install one of them"
    if [ "$_exit_on_error" = "1" ]; then
      exit 1
    fi
    return 1
  fi

  if [ "$_rc" -ne 0 ]; then
    log_error "Failed to download ${_url}"
    if [ "$_exit_on_error" = "1" ]; then
      exit 1
    fi
  fi

  return "$_rc"
}

PKG_NAME="cloudflared2logs"
REPO="zharfanug/${PKG_NAME}"
PKG_URL="https://raw.githubusercontent.com/${REPO}/latest/${PKG_NAME}.py"
PKG_HOME="${HOME}/.${PKG_NAME}"
CONFIG_DIR="${PKG_HOME}/config"
SELF="${SCRIPT_DIR}/${SCRIPT_NAME}"
PY_REQUIREMENTS="requests user-agents"

is_root() {
  [ "$(id -u)" -eq 0 ]
}

systemctl_scope() {
  if is_root; then
    systemctl "$@"
  else
    systemctl --user "$@"
  fi
}

unit_dir() {
  if is_root; then
    printf '%s\n' "/etc/systemd/system"
  else
    printf '%s\n' "${HOME}/.config/systemd/user"
  fi
}

resolve_log_dir() {
  _sys_dir="/var/log/${PKG_NAME}"

  [ -d "$_sys_dir" ] || mkdir -p "$_sys_dir" 2>/dev/null

  if [ -d "$_sys_dir" ] && [ -w "$_sys_dir" ]; then
    printf '%s\n' "$_sys_dir"
  else
    _fallback_dir="${PKG_HOME}/logs"
    mkdir -p "$_fallback_dir"
    printf '%s\n' "$_fallback_dir"
  fi
}

usage() {
  cat <<EOF
Usage:
  ${SCRIPT_NAME} -l                                                    # list instances
  ${SCRIPT_NAME} -a <name> -t <tunnel id> [-ge <pattern>] [-fe]       # add + enable + start instance
  ${SCRIPT_NAME} -rm <name>                                            # stop + disable + remove instance
  ${SCRIPT_NAME} -x [-a <name>] -t <tunnel id> [-ge <pattern>] [-fe]  # run in current terminal

  -ge <pattern>  Python re pattern; matching request URLs (path + query
                 string, re.search) are dropped and never logged. Only
                 valid with -a/-x.
  -fe            Also drop common static file requests (images, fonts,
                 css/js, media) so -ge is free for other things like
                 paths. Only valid with -a/-x.
EOF
}

sync_py() {
  if [ -f "${WORKSPACE_DIR}/${PKG_NAME}.py" ]; then
    log "Copying ${PKG_NAME}.py from ${WORKSPACE_DIR}"
    cp "${WORKSPACE_DIR}/${PKG_NAME}.py" "${PKG_HOME}/${PKG_NAME}.py"
  elif [ ! -f "${PKG_HOME}/${PKG_NAME}.py" ]; then
    log "Downloading ${PKG_NAME}.py from ${PKG_URL}"
    download "$PKG_URL" "${PKG_HOME}/${PKG_NAME}.py" 1
  fi
}

bootstrap() {
  require_cmd python3
  require_cmd cloudflared

  if ! python3 -m venv --help >/dev/null 2>&1; then
    log_error "python3 venv module not found (try: apt install python3-venv)"
    exit 1
  fi

  if [ ! -x "${PKG_HOME}/bin/python3" ]; then
    log "Creating virtualenv at ${PKG_HOME}"
    python3 -m venv "${PKG_HOME}"
  fi

  sync_py

  log "Installing python dependencies: ${PY_REQUIREMENTS}"
  # shellcheck disable=SC2086
  "${PKG_HOME}/bin/pip" install --quiet ${PY_REQUIREMENTS}
}

write_unit() {
  _unit_dir=$(unit_dir)
  _unit_path="${_unit_dir}/${PKG_NAME}@.service"

  if is_root; then
    _wanted_by="multi-user.target"
  else
    _wanted_by="default.target"
  fi

  mkdir -p "$_unit_dir"

  # cmd_exec (invoked below via -x) owns opening the log file itself, so it
  # can mkdir -p the directory on every start — a dir deleted out from under
  # a running instance self-heals on the next restart instead of wedging the
  # unit with EXIT_STDOUT (see write_unit/cmd_exec).
  cat >"$_unit_path" <<EOF
[Unit]
Description=${PKG_NAME} tunnel log formatter (%i)
After=network-online.target

[Service]
Type=simple
EnvironmentFile=${CONFIG_DIR}/%i.conf
ExecStart=${SELF} -x -a %i -t \${TUNNEL_ID}
Restart=on-failure
RestartSec=5

[Install]
WantedBy=${_wanted_by}
EOF
}

cmd_list() {
  _found=false

  for _conf in "${CONFIG_DIR}"/*.conf; do
    [ -e "$_conf" ] || continue

    if [ "$_found" = "false" ]; then
      printf '%-20s | %-36s | %s\n' "NAME" "TUNNEL ID" "STATUS"
      _found=true
    fi

    _name=$(basename "$_conf" .conf)
    _tunnel_id=$(sed -n 's/^TUNNEL_ID=//p' "$_conf")
    _status=$(systemctl_scope is-active "${PKG_NAME}@${_name}" 2>/dev/null)
    [ -n "$_status" ] || _status="unknown"

    printf '%-20s | %-36s | %s\n' "$_name" "$_tunnel_id" "$_status"
  done

  if [ "$_found" = "false" ]; then
    printf 'no instances configured\n'
  fi
}

cmd_add() {
  bootstrap

  mkdir -p "$CONFIG_DIR"
  {
    printf 'TUNNEL_ID=%s\n' "$TUNNEL_ID"
    if [ -n "$GE_PATTERN" ]; then
      printf 'GE_PATTERN=%s\n' "$GE_PATTERN"
    fi
    if [ "$OPT_FE" = "true" ]; then
      printf 'FE=true\n'
    fi
  } >"${CONFIG_DIR}/${NAME}.conf"

  write_unit

  systemctl_scope daemon-reload
  systemctl_scope enable --now "${PKG_NAME}@${NAME}"

  log "Service ${PKG_NAME}@${NAME} enabled and started"
}

cmd_rm() {
  systemctl_scope stop "${PKG_NAME}@${NAME}" 2>/dev/null
  systemctl_scope disable "${PKG_NAME}@${NAME}" 2>/dev/null
  rm -f "${CONFIG_DIR}/${NAME}.conf"
  systemctl_scope daemon-reload

  log "Service ${PKG_NAME}@${NAME} removed"
}

cmd_exec() {
  bootstrap

  # When run as the systemd exec point, -ge/-fe aren't on the command line
  # (only -a/-t are, see write_unit) — fall back to the values saved at
  # `-a` time.
  if [ -n "$NAME" ] && [ -f "${CONFIG_DIR}/${NAME}.conf" ]; then
    if [ -z "$GE_PATTERN" ]; then
      GE_PATTERN=$(sed -n 's/^GE_PATTERN=//p' "${CONFIG_DIR}/${NAME}.conf")
    fi
    if [ "$OPT_FE" = "false" ]; then
      _fe_conf=$(sed -n 's/^FE=//p' "${CONFIG_DIR}/${NAME}.conf")
      [ "$_fe_conf" = "true" ] && OPT_FE=true
    fi
  fi

  # Only redirect to the permanent log file when not attached to a terminal
  # (i.e. actually running as the systemd exec point) — a manual `-x` test
  # run always shows output in the current terminal, per spec, even with
  # -a <name>. mkdir -p runs fresh on every start so a log dir deleted out
  # from under a running instance self-heals on the next restart instead of
  # wedging systemd's own StandardOutput= would (see write_unit).
  if [ -n "$NAME" ] && [ ! -t 1 ]; then
    _log_dir=$(resolve_log_dir)
    mkdir -p "$_log_dir"
    exec >>"${_log_dir}/${NAME}.log" 2>&1
  fi

  set -- --tunnel-id "$TUNNEL_ID"
  [ -n "$NAME" ] && set -- "$@" --name "$NAME"
  [ -n "$GE_PATTERN" ] && set -- "$@" --exclude "$GE_PATTERN"
  [ "$OPT_FE" = "true" ] && set -- "$@" --exclude-files

  exec "${PKG_HOME}/bin/python3" "${PKG_HOME}/${PKG_NAME}.py" "$@"
}

main() {
  if [ $# -eq 0 ]; then
    usage
    exit 1
  fi

  OPT_LIST=false
  OPT_ADD=false
  OPT_RM=false
  OPT_EXEC=false
  OPT_FE=false
  NAME=
  TUNNEL_ID=
  GE_PATTERN=

  while [ $# -gt 0 ]; do
    case "$1" in
      -l)
        OPT_LIST=true
        shift
        ;;
      -a)
        if [ $# -lt 2 ]; then
          usage
          exit 1
        fi
        OPT_ADD=true
        NAME="$2"
        shift 2
        ;;
      -rm)
        if [ $# -lt 2 ]; then
          usage
          exit 1
        fi
        OPT_RM=true
        NAME="$2"
        shift 2
        ;;
      -x)
        OPT_EXEC=true
        shift
        ;;
      -t)
        if [ $# -lt 2 ]; then
          usage
          exit 1
        fi
        TUNNEL_ID="$2"
        shift 2
        ;;
      -ge)
        if [ $# -lt 2 ]; then
          usage
          exit 1
        fi
        GE_PATTERN="$2"
        shift 2
        ;;
      -fe)
        OPT_FE=true
        shift
        ;;
      *)
        usage
        exit 1
        ;;
    esac
  done

  if [ "$OPT_EXEC" = "true" ]; then
    MODE="exec"
  elif [ "$OPT_LIST" = "true" ]; then
    MODE="list"
  elif [ "$OPT_ADD" = "true" ]; then
    MODE="add"
  elif [ "$OPT_RM" = "true" ]; then
    MODE="rm"
  else
    usage
    exit 1
  fi

  if { [ -n "$GE_PATTERN" ] || [ "$OPT_FE" = "true" ]; } && [ "$MODE" != "add" ] && [ "$MODE" != "exec" ]; then
    usage
    exit 1
  fi

  case "$MODE" in
    list)
      require_cmd systemctl
      cmd_list
      ;;
    add)
      if [ -z "$NAME" ] || [ -z "$TUNNEL_ID" ]; then
        usage
        exit 1
      fi
      require_cmd systemctl
      cmd_add
      ;;
    rm)
      if [ -z "$NAME" ]; then
        usage
        exit 1
      fi
      require_cmd systemctl
      cmd_rm
      ;;
    exec)
      if [ -z "$TUNNEL_ID" ]; then
        usage
        exit 1
      fi
      cmd_exec
      ;;
  esac
}

main "$@"

