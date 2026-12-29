# VoipAppz agent

The va-crystal node as **one binary**, next to an existing FreeSWITCH: it sends
FreeSWITCH's events to NATS, serves FreeSWITCH's configuration, and reports to
the mothership.

## Quick install (listen only)

On the FreeSWITCH server, as root. It needs only `curl` and `python3`: no `git`, no `make`.

**Before:** the node exists in the admin (Nodes), with this server's IP in its SIP interfaces.

**1. Download**
```sh
cd /root && curl -fsSL https://github.com/voipappz/agent/archive/refs/heads/main.tar.gz | tar xz && cd agent-main
```

**2. Fill in your three values, and paste**
```sh
export VA_API_URL=https://YOUR-ADMIN-ADDRESS
export NODE_UUID=YOUR-NODE-UUID
export NATS_URL=nats://YOUR-NATS-ADDRESS:4222
```

**3. Install** (asks for your admin email and password, and the NATS token: Enter if none)
```sh
SECRET_KEY=$(od -An -tx1 -N32 /dev/urandom | tr -d ' \n') LISTEN_ONLY=yes sh scripts/wizard.sh
```
It ends with `NATS: connected` and `VoipAppz agent installed`.

**4. Remove your email and password from the server** (the agent runs without them)
```sh
sed -i 's/^VA_API_USER=.*/VA_API_USER=/; s/^VA_API_PASSWORD=.*/VA_API_PASSWORD=/' /etc/va-agent/node.env
```
After the node changes in the admin, run steps 2 to 4 again.

The random `SECRET_KEY` is enough to collect events. Browsers that connect straight
to this agent need the mothership's own key: use the full install below.

## Install, step by step

**Before:** the node exists in the mothership (admin → Nodes → New), and you
have a mothership account (email and password) and the mothership's `SECRET_KEY`.
The box needs `git`, `make`, `curl` and `python3`.

**1. Get the installer** (on the FreeSWITCH box)
```sh
git clone https://github.com/voipappz/agent && cd agent
```

**2. Run the wizard**
```sh
make install
```
It asks five things and does the rest:
```
1/5  Mothership       Mothership URL [https://switch.voipappz.io]:  ← Enter, or your own
2/5  Account          Account email: you@company.com
                      Account password (hidden):
3/5  This node          1) Staging
                        2) tel1
                      Which node is this box (number or name): 2
4/5  NATS and FreeSWITCH
                      NATS URL [https://switch.voipappz.io/nats]: ← Enter
                      NATS token (hidden; Enter if none):
                      FreeSWITCH ESL password [ClueCon]:           ← Enter
                      Listen only? … [yes]:                        ← Enter
5/5  Mothership secret
                      SECRET_KEY (hidden):                         ← from the mothership's .env
Installing … Checking  /health: OK
VoipAppz agent installed
```

**3. Check**
```sh
make status
```

That is all. Everyday commands:

| | |
|---|---|
| `make status` | running and healthy? |
| `make logs` | follow its log |
| `make config` | after the node changed in the mothership |
| `make update` | the latest release |
| `make rollback` | back to the old `va-agent` service |
| `make uninstall` | remove it |

## Install on a remote server that already runs FreeSWITCH

From your own computer, with ssh access to the server (root, or a user with
sudo). It needs `make`, `curl` and `python3` on the server.
```sh
make remote HOST=root@server              # the same wizard, on that server
make remote HOST=root@server DO=status    # or logs, config, update, uninstall
```
Before it installs anything it checks that FreeSWITCH answers and accepts the
password (`event_socket.conf.xml`), that port 4000 is free, and that the chosen
node's IPs are on this server.

- **FreeSWITCH only.** Asterisk is not supported: the wizard says so and stops.
- **FreeSWITCH's configuration is not changed.** The agent logs in to its Event
  Socket and listens to call events.
- **It only listens**, unless you answer `no` to "Listen only?". Then whoever can
  publish to the node's subjects on your NATS can run FreeSWITCH commands
  through it. To change it later: `VA_FREESWITCH_LISTEN_ONLY` (`1` or `0`) in
  `/etc/va-agent/node.env`, then `sudo systemctl restart va-node`.
- **Firewall port 4000**: the agent listens on it on every address.

**One-time code**: `VA_API_URL=https://… INSTALL_CODE=… make install` asks nothing. The
code (from the mothership's `POST /auth/node_install`) stands for the account, the node, the
NATS address and the `va.yaml`; no login is kept on the server. The FreeSWITCH password
is read from its own `event_socket.conf.xml`.

**Unattended** (no questions): set the answers in the environment.
```sh
VA_API_URL=https://… VA_API_USER=… VA_API_PASSWORD=… NODE_NAME=tel1 NATS_TOKEN=… SECRET_KEY=… make install
```

`NODE_UUID=…` works instead of `NODE_NAME`. To keep the answers in a file, write one
`KEY='value'` per line (single quotes), `chmod 600` it, then:
```sh
set -a; . /root/va.env; set +a; make install && rm /root/va.env
```
FreeSWITCH elsewhere than `127.0.0.1:8021`: `FREESWITCH_ESL=host:port`; its password: `FREESWITCH_PASSWORD`. To allow commands: `LISTEN_ONLY=no`.

## Good to know
- Replacing the old `va-agent` (`/opt/event`): the install stops and disables
  it (`make rollback` brings it back). It published on `node:<uuid>` (colon); this one on `node.<uuid>` (dot).
- Settings: `/etc/va-agent/node.env`. Generated, never asked for:
  `/etc/va-agent/agent.env` (the node's uuid, license secrets).
- Every push and release is tested on a fresh GitHub Actions runner:
  [install-test](.github/workflows/install-test.yml).
