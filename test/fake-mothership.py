# A stand-in mothership for the install test: serves one node's va.yaml at
# /api/customers/va_yaml/<uuid> behind Basic auth, as the real API does.
import base64, http.server, json, sys, urllib.parse
UUID, USER, PASS, PORT = sys.argv[1], sys.argv[2], sys.argv[3], int(sys.argv[4])
YAML = f"""---
nodes:
- uuid: {UUID}
  name: ci-node
  roles: [switch]
  profile:
    eventsocket_address: 127.0.0.1
    ip_address_external: 127.0.0.1
    ip_address_internal: 127.0.0.1
sip_interfaces:
- uuid: 00000000-0000-4000-8000-000000000003
  name: ci-node
  node_uuid: {UUID}
  profile:
    ip_address_external: 127.0.0.1
    ip_address_internal: 127.0.0.1
    port_internal: '5070'
    port_external: '5090'
"""
# another server's node: its address (TEST-NET) is never on this machine
OTHER = "00000000-0000-4000-8000-0000000000aa"
GOOD = "Basic " + base64.b64encode(f"{USER}:{PASS}".encode()).decode()
CODES = {"ci-install-code"}  # each works once, as the real ones do
class H(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        if self.headers.get("Authorization") != GOOD:
            self.send_response(401); self.end_headers(); self.wfile.write(b'{"id":"unauthorized"}'); return
        if self.path == "/api/customers/nodes":
            b = ('[\n  {\n    "uuid": "00000000-0000-4000-8000-0000000000aa",\n    "name": "other-node"\n  },\n'
                 f'  {{\n    "uuid": "{UUID}",\n    "name": "ci-node"\n  }}\n]').encode()
            self.send_response(200); self.send_header("Content-Type", "application/json")
        elif self.path == f"/api/customers/va_yaml/{UUID}":
            b = YAML.encode(); self.send_response(200); self.send_header("Content-Type", "application/yaml")
        elif self.path == f"/api/customers/va_yaml/{OTHER}":
            b = YAML.replace(UUID, OTHER).replace("ci-node", "other-node").replace("127.0.0.1", "192.0.2.10").encode()
            self.send_response(200); self.send_header("Content-Type", "application/yaml")
        else:
            b = b'{"id":"not_found"}'; self.send_response(404)
        self.send_header("Content-Length", str(len(b))); self.end_headers(); self.wfile.write(b)
    def do_POST(self):
        form = urllib.parse.parse_qs(self.rfile.read(int(self.headers.get("Content-Length", 0))).decode())
        code = form.get("code", [""])[0]
        if self.path != "/auth/node_install" or code not in CODES:
            self.send_response(401); self.end_headers(); return
        CODES.remove(code)
        b = json.dumps({"uuid": UUID, "name": "ci-node", "nats_url": "nats://127.0.0.1:4222", "va_yaml": YAML}).encode()
        self.send_response(200); self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(b))); self.end_headers(); self.wfile.write(b)
    def log_message(self, *a): pass
http.server.ThreadingHTTPServer(("127.0.0.1", PORT), H).serve_forever()
