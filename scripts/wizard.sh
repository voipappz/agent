#!/bin/sh
# make install: the VoipAppz agent, asked for in four questions.
#
# Each answer can come from the environment instead (unattended / CI):
#   VA_API_URL  VA_API_USER  VA_API_PASSWORD  NODE_NAME  NATS_URL  NATS_TOKEN  SECRET_KEY  FREESWITCH_PASSWORD
#   NODE_UUID (instead of NODE_NAME)
#   INSTALL_CODE (from the admin, once: instead of the account, node, NATS and SECRET_KEY)
#   FREESWITCH_ESL (host:port, default 127.0.0.1:8021)
#   LISTEN_ONLY (yes or no, default yes)
#   ANY_IP=yes (the node's addresses are not on this server, and that is right)
# With no terminal (unattended), defaults are taken without asking.
set -eu
umask 077
cd "$(dirname "$0")/.."
ETC=/etc/va-agent
DEFAULT_API=https://switch.voipappz.io

say()  { printf '%s\n' "$*"; }
step() { printf '\n\033[1m%s\033[0m\n' "$*"; }
die()  { printf '\n\033[31m%s\033[0m\n' "$*" >&2; exit 1; }
SUDO=""; [ "$(id -u)" = 0 ] || SUDO=sudo

has_tty() { [ -c /dev/tty ] && (: < /dev/tty) 2>/dev/null; }
# ask "Question" [default] [silent] [optional]  -> REPLY
ask() {
  if ! has_tty; then
    # unattended: a default or an optional answer is fine; anything else must
    # come from the environment, never a silent loop
    REPLY=${2:-}
    [ -n "$REPLY" ] || [ "${4:-}" = optional ] && return
    die "no terminal to ask \"$1\": set it in the environment (see make help)"
  fi
  _st=""
  if [ -n "${3:-}" ]; then _st=$(stty -g < /dev/tty); stty -echo < /dev/tty; fi
  if [ -n "${2:-}" ]; then printf '  \033[1m%s\033[0m [%s]: ' "$1" "$2" > /dev/tty
  else printf '  \033[1m%s\033[0m: ' "$1" > /dev/tty; fi
  IFS= read -r REPLY < /dev/tty || REPLY=""
  if [ -n "$_st" ]; then stty "$_st" < /dev/tty; printf '\n' > /dev/tty; fi
  [ -n "$REPLY" ] || REPLY=${2:-}
}
# systemd reads node.env literally; these it would change, so refuse them
literal() { case "$2" in *'"'*|*"'"*|*'\\'*|' '*|*' ') die "$1 cannot contain quotes, a backslash, or leading/trailing spaces" ;; esac; }
curl_auth() { printf 'user = "%s:%s"\n' "$(printf '%s' "$API_USER" | sed 's/["\\]/\\&/g')" "$(printf '%s' "$API_PASS" | sed 's/["\\]/\\&/g')"; }

# esl host:port [password]: does FreeSWITCH answer there, and accept the password?
esl() {
  ESL_PW=${2:-} python3 - "$1" <<'PY'
import os, socket, sys
host, _, port = sys.argv[1].rpartition(":")
pw = os.environ["ESL_PW"]
try:
    s = socket.create_connection((host, int(port)), 5); f = s.makefile("rb")
    def reply():
        head = b""
        while True:
            line = f.readline()
            if not line.strip():
                return head.decode(errors="replace")
            head += line
    first = reply()
    if "rude-rejection" in first:
        sys.exit("FreeSWITCH refuses this server (apply-inbound-acl in event_socket.conf.xml)")
    if "auth/request" not in first:
        sys.exit("what answers at %s is not FreeSWITCH" % sys.argv[1])
    if pw:
        s.sendall(b"auth " + pw.encode() + b"\n\n")
        if "+OK" not in reply():
            sys.exit("FreeSWITCH refused the ESL password (event_socket.conf.xml)")
except (OSError, ValueError) as e:
    sys.exit("no FreeSWITCH Event Socket at %s (%s)" % (sys.argv[1], e))
PY
}

printf '\n\033[1mVoipAppz agent\033[0m\n'

step "This server"
case "$(uname -sm)" in "Linux x86_64") ;; *) die "Linux x86_64 only (this is $(uname -sm))" ;; esac
for c in curl python3 systemctl; do command -v $c >/dev/null || die "this server needs $c"; done
# The agent cannot start with such a link (Crystal reads the zone's name as "/UTC").
case "$(readlink /etc/localtime || true)" in */zoneinfo//*)
  die "the timezone link has a double slash, which stops the agent. Fix it, then run this again:
  ${SUDO:+sudo }ln -sfn $(readlink /etc/localtime | sed 's#//*#/#g') /etc/localtime" ;; esac
# held by this agent, or by the old va-agent service that the install replaces: fine
systemctl is-active va-node >/dev/null 2>&1 || systemctl is-active va-agent >/dev/null 2>&1 || ! python3 -c 'import socket; socket.create_connection(("127.0.0.1", 4000), 2)' 2>/dev/null \
  || die "port 4000 is already in use on this server, and the agent needs it"
ESL=${FREESWITCH_ESL:-127.0.0.1:8021}
until why=$(esl "$ESL" 2>&1); do
  say "  $why"
  if command -v asterisk >/dev/null || pgrep -x asterisk >/dev/null 2>&1; then say "  Asterisk is on this server: the agent works with FreeSWITCH only."; fi
  has_tty && [ -z "${FREESWITCH_ESL:-}" ] || die "nothing was installed"
  ask "FreeSWITCH ESL address, host:port (Enter to stop)"; ESL=$REPLY
  [ -n "$ESL" ] || die "nothing was installed"
done
say "  FreeSWITCH answers at $ESL"

# FSPW: the given password, or FreeSWITCH's own (its config, its default), or asked for
fs_password() {
  [ -z "${FSPW:-}" ] || return 0
  FSPW=${FREESWITCH_PASSWORD:-}
  if [ -z "$FSPW" ]; then
    for f in /etc/freeswitch /usr/local/freeswitch/conf /opt/freeswitch/conf /usr/local/freeswitch/etc/freeswitch; do
      f=$f/autoload_configs/event_socket.conf.xml
      p=$($SUDO sed -n 's/.*name="password" *value="\([^"$]*\)".*/\1/p' "$f" 2>/dev/null | tail -1) || p=""
      if [ -n "$p" ] && esl "$ESL" "$p" >/dev/null 2>&1; then FSPW=$p; say "  FreeSWITCH password: from $f"; return 0; fi
    done
    if esl "$ESL" ClueCon >/dev/null 2>&1; then FSPW=ClueCon; say "  FreeSWITCH password: its default"; return 0; fi
    ask "FreeSWITCH ESL password" "ClueCon" silent; FSPW=$REPLY
  fi
  why=$(esl "$ESL" "$FSPW" 2>&1) || die "$why"
  say "  FreeSWITCH accepted the password"
}

step "1/5  Mothership"
API=${VA_API_URL:-}; [ -n "$API" ] || { ask "Mothership URL" "$DEFAULT_API"; API=$REPLY; }
API=${API%/}
case "$API" in https://*|http://127.0.0.1*|http://localhost*) ;; *) die "the mothership URL must be https://" ;; esac

# INSTALL_CODE: the admin's one-time code stands for the account, the node, the
# broker and the va.yaml. FreeSWITCH is checked first, so a code is not spent on
# a server that cannot be installed.
if [ -n "${INSTALL_CODE:-}" ]; then
step "2/5  Install code"
fs_password
got=$(printf 'code=%s' "$INSTALL_CODE" | curl -fsS --data @- "$API/auth/node_install" 2>/dev/null) \
  || die "$API did not accept the install code: it works once, for 15 minutes. Copy a new command from the admin (Nodes, Install agent); nothing was installed"
field() { printf '%s' "$got" | python3 -c 'import json,sys; print(json.load(sys.stdin)[sys.argv[1]])' "$1"; }
NAME=$(field name); uuid=$(field uuid); yaml=$(field va_yaml); NATS_URL=$(field nats_url)
[ -n "$NATS_URL" ] || die "$API gave no NATS address; nothing was installed"
API_USER="" API_PASS="" LISTEN_ONLY=${LISTEN_ONLY:-yes}
# Only browsers that connect straight to this agent need the mothership's key.
# It stays there: this one is local, so such browsers are refused.
SECRET_KEY=${SECRET_KEY:-$(od -An -tx1 -N32 /dev/urandom | tr -d ' \n')}
NATS_TOKEN=${NATS_TOKEN-}
say "  node: $NAME"
else
step "2/5  Account"
API_USER=${VA_API_USER:-}; while [ -z "$API_USER" ]; do ask "Account email"; API_USER=$REPLY; done
API_PASS=${VA_API_PASSWORD:-}; while [ -z "$API_PASS" ]; do ask "Account password (hidden)" "" silent; API_PASS=$REPLY; done
nodes=$(curl_auth | curl -fsS -K - "$API/api/customers/nodes" 2>/dev/null) \
  || die "cannot log in to $API with $API_USER (wrong URL, email or password?)"
names=$(printf '%s' "$nodes" | python3 -c 'import json,sys; print("\n".join(n["name"] for n in json.load(sys.stdin) if n.get("name")))')
[ -n "$names" ] || die "no nodes at $API: create this node there first (Nodes -> New)"
say "  logged in"

step "3/5  This node"
NAME=${NODE_NAME:-}
if [ -z "$NAME" ] && [ -n "${NODE_UUID:-}" ]; then
  NAME=$(printf '%s' "$nodes" | python3 -c 'import json,sys; print(next((n.get("name") or "" for n in json.load(sys.stdin) if n["uuid"] == sys.argv[1]), ""))' "$NODE_UUID")
  [ -n "$NAME" ] || die "no node with uuid $NODE_UUID at $API; nothing was installed"
fi
if [ -z "$NAME" ]; then
  printf '%s\n' "$names" | awk '{ printf "    %d) %s\n", NR, $0 }' > /dev/tty
  # No default but the node named after this server: Enter must not pick another.
  me=$(uname -n); me=$(printf '%s\n' "$names" | grep -xF "${me%%.*}" | head -1 || true)
  for _ in 1 2 3; do
    ask "Which node is this box (number or name)" "$me"
    case "$REPLY" in
      ''|0*) ;;
      *[!0-9]*) NAME=$REPLY ;;
      *) NAME=$(printf '%s\n' "$names" | sed -n "${REPLY}p") ;;
    esac
    [ -z "$NAME" ] || break
  done
  [ -n "$NAME" ] || die "no node chosen; nothing was installed"
fi
count=$(printf '%s\n' "$names" | grep -cxF "$NAME" || true)
[ "$count" = 1 ] || die "need exactly one node named \"$NAME\" at $API (found $count)"
say "  node: $NAME"
uuid=$(printf '%s' "$nodes" | python3 -c 'import json,sys; print(next(n["uuid"] for n in json.load(sys.stdin) if n.get("name") == sys.argv[1]))' "$NAME")
yaml=$(curl_auth | curl -fsS -K - -H 'Accept: application/yaml' "$API/api/customers/va_yaml/$uuid") || die "cannot read the va.yaml of $NAME"
fi
# The node's own addresses, from its va.yaml: is one of them on this server?
ips=$(printf '%s\n' "$yaml" | sed -n '/^nodes:/,/^[a-z]*_*[a-z]*:/p' | sed -n "s/^ *ip_address_[a-z]*: *//p" | tr -d "\"'" | sort -u | tr '\n' ' ')
if ! python3 - $ips <<'PY'
import socket, sys
def here(ip):  # only an address of this server can be bound
    try:
        socket.socket(socket.AF_INET6 if ":" in ip else socket.AF_INET).bind((ip, 0)); return True
    except OSError:
        return False
sys.exit(not any(map(here, sys.argv[1:])))
PY
then
  say "  Is this the right node? Its addresses (${ips:-none set}) are not on this server."
  OK=${ANY_IP:-}; [ -n "$OK" ] || ! has_tty || { ask "Install it as $NAME anyway? yes or no" "no"; OK=$REPLY; }
  case "$OK" in [Yy]|[Yy][Ee][Ss]) ;; *) die "nothing was installed (fix the node's IPs in the mothership, choose another node, or ANY_IP=yes)" ;; esac
fi

step "4/5  NATS and FreeSWITCH"
host=${API#*://}; host=${host%%/*}
# The broker, derived from the mothership as voipappz/installer does: NATS over
# WebSocket at <mothership>/nats, its token as the URL's credential.
scheme=${API%%://*}
NATS=${NATS_URL:-}; [ -n "$NATS" ] || { ask "NATS URL" "$scheme://$host/nats"; NATS=$REPLY; }
case "$NATS" in *://*@*) ;; *)
  TOK=${NATS_TOKEN-}
  if [ -z "${NATS_TOKEN+set}" ]; then ask "NATS token (hidden; Enter if none)" "" silent optional; TOK=$REPLY; fi
  if [ -n "$TOK" ]; then
    case "$TOK" in *[!A-Za-z0-9._~-]*) die "the NATS token must be URL-safe (letters, digits, . _ ~ -)" ;; esac
    NATS="${NATS%%://*}://default:$TOK@${NATS#*://}"
  fi ;;
esac
fs_password
LISTEN=${LISTEN_ONLY:-}; [ -n "$LISTEN" ] || { ask "Listen only? no = VoipAppz may also make, transfer and end calls" "yes"; LISTEN=$REPLY; }
case "$LISTEN" in [Nn]|[Nn][Oo]|0) LISTEN=0 ;; *) LISTEN=1 ;; esac

step "5/5  Mothership secret"
say "  The mothership's SECRET_KEY (its .env): the agent verifies agents' tokens with it."
SKEY=${SECRET_KEY:-}; while [ -z "$SKEY" ]; do ask "SECRET_KEY (hidden)" "" silent; SKEY=$REPLY; done
for v in "account email:$API_USER" "account password:$API_PASS" "node name:$NAME" "NATS URL:$NATS" "ESL password:$FSPW" "SECRET_KEY:$SKEY"; do literal "${v%%:*}" "${v#*:}"; done

step "Installing"
sh ./install.sh >/dev/null
$SUDO tee "$ETC/node.env" >/dev/null <<ENV
# VoipAppz agent settings (written by make install). One KEY=value per line, no quotes.
NODE_NAME=$NAME
VA_API_USER=$API_USER
VA_API_PASSWORD=$API_PASS
NATS_URL=$NATS
API_URL=$API
FREESWITCH_HOST=${ESL%:*}
FREESWITCH_PORT=${ESL##*:}
FREESWITCH_PASSWORD=$FSPW
VA_FREESWITCH_LISTEN_ONLY=$LISTEN
SECRET_KEY=$SKEY
ENV
$SUDO chmod 600 "$ETC/node.env"
if [ -n "${INSTALL_CODE:-}" ]; then printf '%s\n' "$yaml" | $SUDO va-agent-fetch-config "$uuid"; else $SUDO va-agent-fetch-config; fi

step "Checking"
i=0; while [ $i -lt 30 ]; do curl -fsS localhost:4000/health >/dev/null 2>&1 && break; i=$((i+1)); sleep 1; done
curl -fsS localhost:4000/health >/dev/null 2>&1 || {
  $SUDO journalctl -u va-node -n 20 --no-pager || true
  die "the agent is not answering /health after 30s; its last log lines are above"; }
say "  /health: OK"
nats() { curl -fsS localhost:4000/metrics/nats | python3 -c 'import json,sys; d=json.load(sys.stdin); print(d.get("last_error") or ""); sys.exit(not d["connected"])'; }
i=0; until why=$(nats); do i=$((i+1)); [ $i -lt 15 ] || die "installed and running, but not connected to NATS (URL or token wrong?): $why"; sleep 1; done
say "  NATS: connected"

printf '\n\033[1mVoipAppz agent installed\033[0m\n'
say "  node:     $NAME"
if [ "$LISTEN" = 1 ]; then say "  access:   listens only"; else say "  access:   listens and sends commands"; fi
say "  settings: $ETC/node.env"
say "  service:  va-node   (make status, make logs)"
