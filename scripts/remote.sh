#!/bin/sh
# make remote HOST=root@server [DO=status]: run a make target on another server,
# over one ssh connection. The installer travels inside the command, so the
# terminal stays free for the wizard's questions and nothing is left behind.
set -eu
cd "$(dirname "$0")/.."
DO=${DO:-install}
[ -n "${HOST:-}" ] || { echo "which server? make remote HOST=root@server" >&2; exit 1; }
case "$DO" in install|status|logs|config|update|rollback|uninstall) ;; *) echo "DO is one of: install status logs config update rollback uninstall" >&2; exit 1 ;; esac
files=$(tar cz Makefile install.sh scripts/wizard.sh | base64 | tr -d '\n')
exec ssh -t -- "$HOST" "sh -c '
  command -v make >/dev/null && command -v curl >/dev/null && command -v python3 >/dev/null || { echo \"this server needs: make curl python3\"; exit 1; }
  d=\$(mktemp -d) && trap \"rm -rf \$d\" EXIT && echo $files | base64 -d | tar xz -C \$d && cd \$d && make --no-print-directory $DO'"
