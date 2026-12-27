#!/usr/bin/env bash
# Set up, log in to and check a CLIProxyAPI gateway on this host: loopback
# only, one client key, a private credential store, a systemd user unit that
# this script never enables.
#
#   gateway.sh install <values.json>   download the pinned release (checksum and
#                                      architecture verified), write config, client
#                                      key and unit; start nothing
#   gateway.sh login   <values.json>   owner's interactive OAuth login (no browser
#                                      on this host)
#   gateway.sh start   <values.json>   daemon-reload and start the user unit
#   gateway.sh stop    <values.json>   stop the user unit
#   gateway.sh check   <values.json>   files, permissions, unit and, when the
#                                      service runs, live endpoint probes
#   gateway.sh verify-owner <values.json>
#                                      exit 0 only when the active managed user
#                                      service's main PID runs the checksum-verified
#                                      binary and is the sole listener on
#                                      127.0.0.1:<port>; exit 2 otherwise. Sends no
#                                      request and never reads or transmits the key
#   gateway.sh smoke   <values.json>   one tiny real inference call (uses the login)
#
# <values.json> is read with jq, never sourced. Only this part is used:
#   {"gateway": {"port": 8317, "version": "8.1.38", "client_key_file": "/abs/client.key"},
#    "worker":  {"small_model": "<optional, smoke only>"}}
#
# Locations (override for tests or a second user; absolute, no spaces):
#   GATEWAY_CONFIG_DIR  default ${XDG_CONFIG_HOME:-~/.config}/cliproxyapi      (config.yaml)
#   GATEWAY_DATA_DIR    default ${XDG_DATA_HOME:-~/.local/share}/cliproxyapi
#                         releases/<version>/  auth/ (credentials)  .gateway.lock
#   GATEWAY_UNIT_DIR    default ${XDG_CONFIG_HOME:-~/.config}/systemd/user     (cliproxyapi.service)
#   GATEWAY_OAUTH_CALLBACK_PORT  login callback port (default: upstream's 54545)
#
# Output lines start with OK, WARN, FAIL or INFO. Nothing secret is printed;
# the client key never appears in arguments. Exit codes: 0 ok, 1 usage, values
# or precondition error (including a refusal to overwrite a file this script
# does not manage), 2 check or smoke found a failure.
#
# EXPERIMENTAL: routing a consumer Claude subscription login through a proxy
# may violate the provider's terms and can get the account restricted. This is
# not a supported setup; an API key is.
set -uo pipefail
umask 077

SERVICE=cliproxyapi.service
MARKER="# managed-by: agent-worker gateway.sh"
UPSTREAM="https://github.com/router-for-me/CLIProxyAPI"
DEFAULT_SMALL_MODEL="claude-haiku-4-5-20251001"
PATH_RE='^/[A-Za-z0-9._/+@=,:~-]*$'

ok()   { echo "OK    $*"; }
warn() { echo "WARN  $*"; }
fail() { echo "FAIL  $*"; FAILS=$((FAILS + 1)); }
info() { echo "INFO  $*"; }
die()  { echo "FAIL  $*" >&2; exit 1; }
FAILS=0
WORK=""
cleanup() { [ -n "$WORK" ] && [ -d "$WORK" ] && rm -rf -- "$WORK"; }
trap cleanup EXIT

terms_warning() {
  warn "experimental: a consumer Claude subscription login behind this gateway may violate the provider's terms and can get the account restricted; owner's risk, not a supported setup (an API key is)"
}

need() { command -v "$1" >/dev/null 2>&1 || die "missing tool: $1"; }

# safe_path <label> <path>: absolute, no spaces, no '..', no trailing slash.
safe_path() {
  local p=$2
  [[ $p =~ $PATH_RE ]] && [[ $p != */ ]] && [[ /$p/ != */../* ]] || die "$1 must be an absolute path without spaces, '..' or special characters: $p"
}

# ---------------------------------------------------------------- values ----

load_values() {
  local f=$1
  [ -f "$f" ] && [ -r "$f" ] || die "values file not readable: $f"
  jq -e '.gateway | type == "object"' "$f" >/dev/null 2>&1 || die "values file: missing top-level \"gateway\" object"
  GW_PORT=$(jq -r '.gateway.port | if type == "number" and . == floor then tostring else "" end' "$f")
  GW_VERSION=$(jq -r '.gateway.version | if type == "string" then . else "" end' "$f")
  GW_KEY_FILE=$(jq -r '.gateway.client_key_file | if type == "string" then . else "" end' "$f")
  SMALL_MODEL=$(jq -r '.worker.small_model // "" | if type == "string" then . else "" end' "$f")
  [[ $GW_PORT =~ ^[0-9]+$ ]] && [ "$GW_PORT" -ge 1024 ] && [ "$GW_PORT" -le 65535 ] || die "gateway.port must be an integer from 1024 to 65535"
  [[ $GW_VERSION =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || die "gateway.version must look like 8.1.38"
  safe_path gateway.client_key_file "$GW_KEY_FILE"
  [[ $SMALL_MODEL =~ ^[A-Za-z0-9._-]+$ ]] || SMALL_MODEL=$DEFAULT_SMALL_MODEL

  CFG_DIR=${GATEWAY_CONFIG_DIR:-${XDG_CONFIG_HOME:-$HOME/.config}/cliproxyapi}
  DATA_DIR=${GATEWAY_DATA_DIR:-${XDG_DATA_HOME:-$HOME/.local/share}/cliproxyapi}
  UNIT_DIR=${GATEWAY_UNIT_DIR:-${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user}
  safe_path GATEWAY_CONFIG_DIR "$CFG_DIR"
  safe_path GATEWAY_DATA_DIR "$DATA_DIR"
  safe_path GATEWAY_UNIT_DIR "$UNIT_DIR"
  CONFIG=$CFG_DIR/config.yaml
  AUTH_DIR=$DATA_DIR/auth
  REL_DIR=$DATA_DIR/releases/$GW_VERSION
  BIN=$REL_DIR/cli-proxy-api
  UNIT=$UNIT_DIR/$SERVICE
  LOCK=$DATA_DIR/.gateway.lock
  CB_PORT=${GATEWAY_OAUTH_CALLBACK_PORT:-}
  [ -z "$CB_PORT" ] || { [[ $CB_PORT =~ ^[0-9]+$ ]] && [ "$CB_PORT" -ge 1024 ] && [ "$CB_PORT" -le 65535 ]; } || die "GATEWAY_OAUTH_CALLBACK_PORT must be 1024-65535"
  [ "$(id -u)" -ne 0 ] || die "run as the unprivileged owner of the gateway, not root"
}

# ------------------------------------------------------------ filesystem ----

mode_of() { stat -c %a "$1" 2>/dev/null; }
private_mode() { local m; m=$(mode_of "$1") || return 1; (( (8#$m & 077) == 0 )); }

# ensure_dir <dir>: create private (700) when missing; never follow a symlink.
ensure_dir() {
  [ -L "$1" ] && die "refusing symlinked directory: $1"
  if [ -d "$1" ]; then return 0; fi
  [ -e "$1" ] && die "not a directory: $1"
  mkdir -p -m 700 "$1" || die "cannot create $1"
}

# write_private <dest> <mode>: stdin to dest atomically; echoes changed|same.
write_private() {
  local dest=$1 mode=$2 tmp
  tmp=$(mktemp "$dest.XXXXXX") || die "cannot write beside $dest"
  cat >"$tmp"
  if [ -f "$dest" ] && cmp -s "$tmp" "$dest"; then
    rm -f -- "$tmp"; chmod "$mode" "$dest"; echo same; return 0
  fi
  chmod "$mode" "$tmp" && mv -f -- "$tmp" "$dest" || { rm -f -- "$tmp"; die "cannot update $dest"; }
  echo changed
}

is_managed() { [ -f "$1" ] && [[ $(head -n1 "$1") == "$MARKER"* ]]; }

# --------------------------------------------------------------- client key -

KEY=""
# read_key: 0 key loaded, 1 file absent, 2 unusable (symlink or malformed).
read_key() {
  KEY=""
  [ -L "$GW_KEY_FILE" ] && return 2
  [ -f "$GW_KEY_FILE" ] || return 1
  [ "$(wc -l <"$GW_KEY_FILE")" -le 1 ] || return 2
  KEY=$(head -n1 "$GW_KEY_FILE")
  [[ $KEY =~ ^[A-Za-z0-9._~-]{24,128}$ ]] || { KEY=""; return 2; }
}

ensure_key() {
  read_key; local rc=$?
  [ "$rc" -ne 2 ] || die "client key file is a symlink or not a usable key (one line of 24-128 chars A-Za-z0-9._~-); remove it to generate a new one"
  if [ "$rc" -eq 0 ]; then
    if ! private_mode "$GW_KEY_FILE"; then
      chmod 600 "$GW_KEY_FILE" || die "cannot restrict client key file permissions"
      warn "client key file was readable by others; mode set to 600"
    fi
    ok "client key reused from existing file"
    return
  fi
  ensure_dir "$(dirname "$GW_KEY_FILE")"
  local k; k=$(od -An -tx1 -N32 /dev/urandom | tr -d ' \n')
  [ ${#k} -eq 64 ] || die "could not read random bytes"
  ( set -C; printf '%s\n' "$k" >"$GW_KEY_FILE" ) 2>/dev/null || die "cannot create client key file (exists concurrently?)"
  chmod 600 "$GW_KEY_FILE"
  KEY=$k
  ok "client key generated (mode 600)"
}

# ------------------------------------------------------------------ binary --

host_arch() {
  [ "$(uname -s)" = Linux ] || die "Linux only (this host: $(uname -s))"
  case $(uname -m) in
    x86_64|amd64)  ASSET_ARCH=amd64   ELF_MACHINE=3e00 ;;
    aarch64|arm64) ASSET_ARCH=aarch64 ELF_MACHINE=b700 ;;
    *) die "unsupported CPU architecture: $(uname -m) (release has amd64 and aarch64 builds)" ;;
  esac
}

# elf_matches <file>: 64-bit little-endian ELF built for this host's CPU.
elf_matches() {
  local h; h=$(od -An -tx1 -N20 "$1" 2>/dev/null | tr -d ' \n')
  [ ${#h} -eq 40 ] && [ "${h:0:8}" = 7f454c46 ] && [ "${h:8:2}" = 02 ] && [ "${h:10:2}" = 01 ] && [ "${h:36:4}" = "$ELF_MACHINE" ]
}

verify_binary() {
  [ -f "$BIN" ] && [ -x "$BIN" ] && [ -f "$REL_DIR/binary.sha256" ] &&
    ( cd "$REL_DIR" && sha256sum -c --status binary.sha256 ) && elf_matches "$BIN"
}

fetch_release() {
  local asset="CLIProxyAPI_${GW_VERSION}_linux_${ASSET_ARCH}_no-plugin.tar.gz"
  local base="$UPSTREAM/releases/download/v${GW_VERSION}"
  local curlopt=(--proto '=https' --tlsv1.2 -fsSL --retry 3 --connect-timeout 20 --max-time 900)
  ensure_dir "$DATA_DIR/releases"
  WORK=$(mktemp -d "$DATA_DIR/releases/.tmp.XXXXXX") || die "cannot create work dir"
  info "downloading $asset (no-plugin build: no in-process plugins)"
  curl "${curlopt[@]}" -o "$WORK/checksums.txt" "$base/checksums.txt" || die "cannot download checksums.txt for v$GW_VERSION (wrong version, or $UPSTREAM unreachable through the proxy?)"
  curl "${curlopt[@]}" -o "$WORK/$asset" "$base/$asset" || die "cannot download $asset"
  local want n
  n=$(awk -v a="$asset" '$2 == a' "$WORK/checksums.txt" | wc -l)
  [ "$n" -eq 1 ] || die "checksums.txt lists $asset $n times (expected once)"
  want=$(awk -v a="$asset" '$2 == a {print $1}' "$WORK/checksums.txt")
  [[ $want =~ ^[0-9a-f]{64}$ ]] || die "checksums.txt entry for $asset is malformed"
  [ "$(sha256sum "$WORK/$asset" | cut -d' ' -f1)" = "$want" ] || die "SHA-256 mismatch for $asset; nothing installed"
  ok "SHA-256 of $asset matches upstream checksums.txt"
  local members; members=$(tar -tzf "$WORK/$asset") || die "cannot list archive"
  grep -qx 'cli-proxy-api' <<<"$members" || die "archive has no cli-proxy-api member"
  mkdir "$WORK/x" && tar -xzf "$WORK/$asset" -C "$WORK/x" --no-same-owner cli-proxy-api || die "extraction failed"
  chmod 700 "$WORK/x/cli-proxy-api"
  elf_matches "$WORK/x/cli-proxy-api" || die "extracted binary is not a 64-bit ELF for $(uname -m)"
  ok "binary is an ELF for $(uname -m)"
  ( cd "$WORK/x" && sha256sum cli-proxy-api >binary.sha256 ) || die "cannot record binary checksum"
  printf '%s  %s\n' "$want" "$asset" >"$WORK/x/archive.sha256"
  [ -e "$REL_DIR" ] && die "$REL_DIR exists but failed verification; inspect or move it aside, then rerun install"
  mv -- "$WORK/x" "$REL_DIR" || die "cannot move release into place"
  ok "installed $REL_DIR"
}

# ------------------------------------------------------------- templates ----

SERVER_ID=""
pick_server_id() {
  SERVER_ID=""
  if is_managed "$CONFIG"; then
    SERVER_ID=$(awk '$1 == "server-id:" {gsub(/"/, "", $2); print $2; exit}' "$CONFIG")
  fi
  [[ $SERVER_ID =~ ^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$ ]] && return
  SERVER_ID=$(tr 'A-F' 'a-f' </proc/sys/kernel/random/uuid 2>/dev/null)
  [[ $SERVER_ID =~ ^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$ ]] || die "cannot generate a server id"
}

render_config() {
  cat <<EOF
$MARKER (edit the values file and rerun install; manual edits are overwritten)
config-version: 8

server:
  # Pre-set so the service never has to rewrite this file.
  server-id: "$SERVER_ID"
  host: "127.0.0.1"
  port: $GW_PORT
  discovery:
    enabled: false

# No management API (empty key: 404) and no control panel download.
management:
  allow-remote: false
  secret-key: ""
  disable-control-panel: true

access:
  api-keys:
    - "$KEY"

oauth:
  auth-dir: "$AUTH_DIR"

upstream:
  claude:
    # Pass the caller's system prompt through unchanged; do not disguise the client.
    disable-claude-cloak-mode: true

observability:
  logs:
    debug: false
    logging-to-file: false
    request-log: false
  usage:
    usage-statistics-enabled: false
  pprof:
    enable: false
EOF
}

render_unit() {
  cat <<EOF
$MARKER (rerun install to change; manual edits are overwritten)
[Unit]
Description=CLIProxyAPI gateway (loopback only, experimental subscription login)
Documentation=$UPSTREAM
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
WorkingDirectory=$DATA_DIR
ExecStart=$BIN --config $CONFIG --local-model
Restart=on-failure
RestartSec=10
UMask=0077
NoNewPrivileges=yes

[Install]
WantedBy=default.target
EOF
}

# --------------------------------------------------------------- helpers ----

# api_code <path> [auth] : HTTP status of GET http://127.0.0.1:<port><path>; 000 when unreachable.
# The key goes through curl's config on stdin, never through arguments.
api_code() {
  local c
  if [ "${2:-}" = auth ]; then
    c=$(printf 'header = "Authorization: Bearer %s"\n' "$KEY" | curl --noproxy '*' -sS -o /dev/null -w '%{http_code}' --max-time 5 -K - "http://127.0.0.1:$GW_PORT$1" 2>/dev/null)
  else
    c=$(curl --noproxy '*' -sS -o /dev/null -w '%{http_code}' --max-time 5 "http://127.0.0.1:$GW_PORT$1" 2>/dev/null)
  fi
  echo "${c:-000}"
}

cred_count() { find "$AUTH_DIR" -maxdepth 1 -type f -name '*.json' 2>/dev/null | wc -l; }

# verify_owner: 0 when the active managed user service's main process runs the
# verified $BIN and is the only listener, on 127.0.0.1:$GW_PORT. 3 when the
# service is not active, 1 when ownership cannot be established (OWNER_WHY set).
# Authenticated probes must never run unless this returns 0.
OWNER_WHY=""
verify_owner() {
  OWNER_WHY=""
  command -v systemctl >/dev/null 2>&1 && command -v ss >/dev/null 2>&1 || { OWNER_WHY="systemctl or ss missing"; return 1; }
  is_managed "$UNIT" || { OWNER_WHY="no managed unit"; return 1; }
  verify_binary || { OWNER_WHY="binary not verified"; return 1; }
  local out state pid exe want line
  out=$(systemctl --user show "$SERVICE" -p ActiveState -p MainPID 2>/dev/null) || { OWNER_WHY="cannot query the user service manager"; return 1; }
  state=$(sed -n 's/^ActiveState=//p' <<<"$out"); pid=$(sed -n 's/^MainPID=//p' <<<"$out")
  [ "$state" = active ] || return 3
  [[ $pid =~ ^[0-9]+$ ]] && [ "$pid" -gt 1 ] || { OWNER_WHY="service has no main PID"; return 1; }
  exe=$(readlink "/proc/$pid/exe" 2>/dev/null) && want=$(readlink -f "$BIN") && [ "$exe" = "$want" ] || { OWNER_WHY="main PID does not run the verified binary"; return 1; }
  out=$(ss -ltnpH "sport = :$GW_PORT" 2>/dev/null) || { OWNER_WHY="cannot list sockets"; return 1; }
  [ -n "$out" ] || { OWNER_WHY="service has no listener on port $GW_PORT"; return 1; }
  while IFS= read -r line; do
    [ -n "$line" ] || continue
    [ "$(awk '{print $4}' <<<"$line")" = "127.0.0.1:$GW_PORT" ] || { OWNER_WHY="a listener on port $GW_PORT is not 127.0.0.1"; return 1; }
    grep -Eq "[(,]pid=$pid[,)]" <<<"$line" && ! grep -E -o 'pid=[0-9]+' <<<"$line" | grep -qvx "pid=$pid" || { OWNER_WHY="listener on port $GW_PORT belongs to another process"; return 1; }
  done <<<"$out"
}

# run_check_config: upstream's read-only validation; prints OK or FAIL lines.
run_check_config() {
  local out rc
  verify_binary || { fail "not running upstream --check-config: binary is not verified"; return; }
  out=$("$BIN" --check-config --config "$CONFIG" 2>&1); rc=$?
  if [ $rc -eq 0 ] && jq -e '.valid == true and .summary.host == "127.0.0.1" and .summary.port == '"$GW_PORT"' and .summary.management_enabled == false and .summary.plugins_enabled == false and .summary.tls_enabled == false and .summary.api_key_count == 1' <<<"$out" >/dev/null 2>&1; then
    ok "upstream --check-config: valid; loopback, one client key, management and plugins off"
  else
    fail "upstream --check-config rejected the config (exit $rc): $(jq -r '[.errors[]?.message] | join("; ")' <<<"$out" 2>/dev/null | tr -d '\r' | head -c 400)"
  fi
}

lock_data() {
  need flock
  [ ! -L "$DATA_DIR" ] && [ -d "$DATA_DIR" ] || die "data directory missing or a symlink: $DATA_DIR"
  [ ! -L "$LOCK" ] || die "refusing symlinked lock file: $LOCK"
  # Append mode: never truncates. Then prove the open fd is the regular file at $LOCK.
  exec 9>>"$LOCK" || die "cannot open lock $LOCK"
  [ -f "$LOCK" ] && [ ! -L "$LOCK" ] && [ "$(stat -L -c %d:%i /proc/self/fd/9 2>/dev/null)" = "$(stat -c %d:%i "$LOCK" 2>/dev/null)" ] || die "lock file is not a plain regular file: $LOCK"
  flock -n 9 || die "another gateway.sh run holds $LOCK"
}

common_tools() { need jq; need curl; need sha256sum; need tar; need od; need awk; need stat; need mktemp; need cmp; }

# ----------------------------------------------------------------- install --

do_install() {
  common_tools; need flock; host_arch
  terms_warning
  [ -L "$CONFIG" ] && die "$CONFIG is a symlink; not touching it"
  [ -L "$UNIT" ] && die "$UNIT is a symlink; not touching it"
  [ -f "$CONFIG" ] && ! is_managed "$CONFIG" && die "$CONFIG exists and is not managed by this script; move it aside or point GATEWAY_CONFIG_DIR elsewhere (not touched)"
  [ -f "$UNIT" ] && ! is_managed "$UNIT" && die "$UNIT exists and is not managed by this script; move it aside or point GATEWAY_UNIT_DIR elsewhere (not touched)"
  [ -e "$CONFIG" ] && [ ! -f "$CONFIG" ] && die "$CONFIG is not a regular file"
  ensure_dir "$CFG_DIR"; ensure_dir "$DATA_DIR"; ensure_dir "$DATA_DIR/releases"; ensure_dir "$AUTH_DIR"
  chmod 700 "$AUTH_DIR" 2>/dev/null
  lock_data
  ensure_key

  if verify_binary; then ok "release $GW_VERSION already installed and verified"; else fetch_release; fi

  pick_server_id
  local st
  st=$(render_config | write_private "$CONFIG" 600) || exit 1; ok "config $st ($CONFIG, mode 600)"
  [ -d "$UNIT_DIR" ] || mkdir -p -m 755 "$UNIT_DIR" || die "cannot create $UNIT_DIR"
  st=$(render_unit | write_private "$UNIT" 644) || exit 1; ok "unit $st ($UNIT); not enabled, not started"
  run_check_config
  local n; n=$(cred_count)
  if [ "$n" -gt 0 ]; then info "$n credential file(s) already in the auth directory (preserved)"; else info "no login yet: run 'gateway.sh login'"; fi
  [ "$FAILS" -eq 0 ] || exit 2
  info "next: gateway.sh login <values>; then gateway.sh start <values>; then gateway.sh check <values>"
}

# ------------------------------------------------------------------- login --

do_login() {
  common_tools; need flock; host_arch
  [ -f "$CONFIG" ] && is_managed "$CONFIG" || die "no managed config at $CONFIG; run install first"
  verify_binary || die "release $GW_VERSION is missing or failed verification; run install"
  [ -t 0 ] && [ -t 1 ] || die "login is interactive: run it from a terminal the owner is attached to"
  lock_data
  terms_warning
  echo "This signs in the OWNER's Claude subscription for use behind this gateway." >&2
  local ans
  read -r -p "Type 'I accept the risk' to continue: " ans
  [ "$ans" = "I accept the risk" ] || die "not confirmed; nothing changed"
  local port=${CB_PORT:-54545}
  info "the callback listens on 127.0.0.1:$port of THIS host. On the machine with the browser, first run in another terminal:"
  info "  ssh -N -L $port:127.0.0.1:$port <user>@<this-host>"
  info "then open the printed authorization URL in that browser. Tokens are never printed; they are written to the private auth directory."
  WORK=$(mktemp -d "$DATA_DIR/.login.XXXXXX") || die "cannot create work dir"
  touch "$WORK/stamp"; sleep 1
  local args=(--config "$CONFIG" --claude-login --no-browser)
  [ -z "$CB_PORT" ] || args+=(--oauth-callback-port "$CB_PORT")
  "$BIN" "${args[@]}"
  local rc=$?
  # Upstream exits 0 on most login failures: judge by the credential file.
  local new; new=$(find "$AUTH_DIR" -maxdepth 1 -type f -name '*.json' -newer "$WORK/stamp" 2>/dev/null)
  if [ -z "$new" ]; then
    fail "login did not store a credential (exit $rc)"; exit 2
  fi
  while IFS= read -r f; do chmod 600 "$f"; done <<<"$new"
  ok "credential stored ($(printf '%s\n' "$new" | wc -l) new or refreshed file(s), mode 600; names not shown)"
  info "next: gateway.sh start <values> (if not running), then gateway.sh check and smoke"
}

# --------------------------------------------------------------- start/stop -

user_systemd() {
  need systemctl
  [ -z "${GATEWAY_UNIT_DIR:-}" ] || [ "$GATEWAY_UNIT_DIR" = "${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user" ] || die "GATEWAY_UNIT_DIR is not the user manager's unit directory; start/stop only work with the default"
  systemctl --user show-environment >/dev/null 2>&1 || die "no systemd user manager reachable (needs a user session or linger)"
}

do_start() {
  need jq; need curl; need stat; host_arch
  is_managed "$UNIT" || die "no managed unit at $UNIT; run install first"
  verify_binary || die "release $GW_VERSION failed verification; run install"
  [ "$(cred_count)" -gt 0 ] || warn "no credential yet (login first); the service will answer but cannot reach the provider"
  user_systemd
  systemctl --user daemon-reload || die "daemon-reload failed"
  systemctl --user start "$SERVICE" || die "start failed; see: journalctl --user -u $SERVICE"
  ok "$SERVICE started (not enabled at boot)"
}

do_stop() {
  is_managed "$UNIT" || die "no managed unit at $UNIT; refusing to stop an unrelated service"
  user_systemd
  systemctl --user stop "$SERVICE" || die "stop failed"
  ok "$SERVICE stopped"
}

# ------------------------------------------------------------------- check --

do_check() {
  common_tools; host_arch
  terms_warning
  local f m
  for f in "$CFG_DIR" "$DATA_DIR" "$AUTH_DIR"; do
    if [ -d "$f" ] && private_mode "$f"; then ok "private directory $f"; else fail "directory missing or readable by others: $f"; fi
  done
  if read_key; then
    private_mode "$GW_KEY_FILE" && ok "client key file present, mode $(mode_of "$GW_KEY_FILE")" || fail "client key file readable by others"
  else
    fail "client key file missing or unusable: $GW_KEY_FILE"
  fi
  if verify_binary; then ok "release $GW_VERSION: binary checksum and architecture verified"; else fail "release $GW_VERSION missing or failed verification (run install)"; fi
  [ -f "$REL_DIR/archive.sha256" ] && info "archive checksum recorded: $(cut -c1-16 "$REL_DIR/archive.sha256")..."
  if is_managed "$CONFIG"; then
    private_mode "$CONFIG" && ok "config mode $(mode_of "$CONFIG")" || fail "config readable by others"
    if [ -n "$KEY" ]; then
      pick_server_id
      if render_config | cmp -s - "$CONFIG"; then ok "config equals the rendered template (loopback, no management, no request log, cloak mode off, key matches key file)"; else fail "config differs from the rendered template (manual edit, other values, or rotated key); rerun install"; fi
    fi
    run_check_config
  else
    fail "no managed config at $CONFIG"
  fi
  if is_managed "$UNIT"; then
    if render_unit | cmp -s - "$UNIT"; then ok "unit matches the rendered template ($UNIT)"; else fail "unit differs from the rendered template; rerun install"; fi
    if command -v systemd-analyze >/dev/null 2>&1; then
      systemd-analyze --user verify "$UNIT" >/dev/null 2>&1 && ok "systemd-analyze verify passed" || fail "systemd-analyze verify reported problems"
    fi
    if command -v systemctl >/dev/null 2>&1 && systemctl --user show-environment >/dev/null 2>&1 && [ -z "${GATEWAY_UNIT_DIR:-}" ]; then
      info "unit enabled: $(systemctl --user is-enabled "$SERVICE" 2>&1 | head -n1); active: $(systemctl --user is-active "$SERVICE" 2>&1 | head -n1)"
    fi
  else
    fail "no managed unit at $UNIT"
  fi
  local n; n=$(cred_count)
  if [ "$n" -eq 0 ]; then warn "no credential in the auth directory: run login"; else
    ok "$n credential file(s) in the auth directory"
    local bad=0
    while IFS= read -r f; do private_mode "$f" || bad=$((bad + 1)); done < <(find "$AUTH_DIR" -maxdepth 1 -type f)
    [ "$bad" -eq 0 ] || fail "$bad file(s) in the auth directory readable by others"
  fi
  probe_live
  [ "$FAILS" -eq 0 ] && { ok "check passed"; exit 0; }
  fail "$FAILS problem(s)"; exit 2
}

probe_live() {
  local c rc
  verify_owner; rc=$?
  if [ "$rc" -eq 3 ]; then
    if [ "$(api_code /v1/models)" = 000 ]; then info "service not active and nothing listens on 127.0.0.1:$GW_PORT; live probes skipped"; else fail "port $GW_PORT is in use but the managed service is not active; no key sent"; fi
    return
  fi
  if [ "$rc" -ne 0 ]; then fail "cannot establish that the managed service owns 127.0.0.1:$GW_PORT ($OWNER_WHY); live probes skipped, no key sent"; return; fi
  ok "listener on 127.0.0.1:$GW_PORT belongs to the verified service process"
  c=$(api_code /v1/models)
  [ "$c" = 401 ] && ok "no client key: 401" || fail "no client key: HTTP $c (expected 401)"
  c=$(printf 'header = "Authorization: Bearer invalid-%s"\n' "$$" | curl --noproxy '*' -sS -o /dev/null -w '%{http_code}' --max-time 5 -K - "http://127.0.0.1:$GW_PORT/v1/models" 2>/dev/null)
  [ "$c" = 401 ] && ok "wrong client key: 401" || fail "wrong client key: HTTP ${c:-000} (expected 401)"
  if [ -n "$KEY" ]; then
    c=$(api_code /v1/models auth)
    [ "$c" = 200 ] && ok "client key accepted: /v1/models 200 (does not prove upstream inference; run smoke)" || fail "client key: /v1/models HTTP $c (expected 200)"
  fi
  local p
  for p in /v0/management/config /v8/management/config /management.html; do
    c=$(api_code "$p")
    [ "$c" = 404 ] && ok "$p: 404" || fail "$p: HTTP $c (expected 404; management must be off)"
  done
}

# ------------------------------------------------------------------- smoke --

do_smoke() {
  common_tools
  read_key || die "client key file missing or unusable: $GW_KEY_FILE"
  host_arch
  verify_owner || { echo "FAIL  cannot establish that the managed service owns 127.0.0.1:$GW_PORT (${OWNER_WHY:-service not active}); no key sent" >&2; exit 2; }
  WORK=$(mktemp -d "${TMPDIR:-/tmp}/gateway-smoke.XXXXXX") || die "cannot create work dir"
  jq -n --arg m "$SMALL_MODEL" '{model:$m, max_tokens:16, messages:[{role:"user", content:"Reply with the single word OK."}]}' >"$WORK/req.json"
  local code
  code=$(printf 'header = "Authorization: Bearer %s"\n' "$KEY" | curl --noproxy '*' -sS -o "$WORK/resp.json" -w '%{http_code}' --max-time 90 -K - \
    -H 'content-type: application/json' -H 'anthropic-version: 2023-06-01' \
    --data-binary @"$WORK/req.json" "http://127.0.0.1:$GW_PORT/v1/messages" 2>/dev/null)
  code=${code:-000}
  if [ "$code" = 200 ]; then
    local t; t=$(jq -r '[.content[]? | select(.type == "text") | .text] | join("")' "$WORK/resp.json" 2>/dev/null)
    if [ -n "$t" ]; then ok "$SMALL_MODEL answered through the gateway (HTTP 200, ${#t} chars of text)"; exit 0; fi
    fail "HTTP 200 but no text in the reply"; exit 2
  fi
  if [ "$code" = 000 ]; then fail "gateway not reachable on 127.0.0.1:$GW_PORT (is it started?)"; exit 2; fi
  fail "inference failed: HTTP $code"
  exit 2
}

do_verify_owner() {
  need stat; need sha256sum; need od; need awk; host_arch
  local rc
  verify_owner; rc=$?
  case $rc in
    0) ok "managed service owns 127.0.0.1:$GW_PORT: main PID runs the verified binary and is the only listener"; exit 0 ;;
    3) fail "managed service is not active"; exit 2 ;;
    *) fail "cannot establish ownership of 127.0.0.1:$GW_PORT ($OWNER_WHY)"; exit 2 ;;
  esac
}

# -------------------------------------------------------------------- main --

usage() { sed -n '2,/^# <values.json>/p' "$0" | sed 's/^# \{0,1\}//' >&2; exit 1; }

[ $# -eq 2 ] || usage
ACTION=$1
need jq
load_values "$2"
case $ACTION in
  install) do_install ;;
  login)   do_login ;;
  start)   do_start ;;
  stop)    do_stop ;;
  check)   do_check ;;
  smoke)   do_smoke ;;
  verify-owner) do_verify_owner ;;
  *)       usage ;;
esac
