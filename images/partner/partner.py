"""Mock partner API (api.partner.example, 203.0.113.200:443).

Synthetic data only. Logs who connected, so the lab can show the NAT's public
address (203.0.113.10) arriving here instead of the app server's private address.
Failure switches (slow / fail / reset / bad-chain) are added in M2-M3, after the M1 review.
"""
import json
import ssl
import sys
import time
import uuid
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

ADDR = ("203.0.113.200", 443)


def log(msg):
    print(time.strftime("%H:%M:%S ") + msg, flush=True)


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"  # keep-alive, so connections can be reused
    server_version = "partner-mock"
    sys_version = ""

    def _send(self, code, obj):
        out = json.dumps(obj).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(out)))
        self.end_headers()
        self.wfile.write(out)

    def do_GET(self):
        if self.path == "/health":
            self._send(200, {"status": "ok"})
        else:
            self._send(404, {"error": "not found"})

    def do_POST(self):
        length = int(self.headers.get("Content-Length", 0))
        body = self.rfile.read(length) if length else b""
        if self.path != "/v1/charge":
            self._send(404, {"error": "not found"})
            return
        ref = "ptr_" + uuid.uuid4().hex[:12]
        self._send(200, {"status": "approved", "partner_ref": ref})
        src, port = self.client_address[:2]
        log(f'partner: from {src}:{port} "POST /v1/charge" 200 partner_ref={ref} '
            f'idempotency_key={self.headers.get("Idempotency-Key", "-")} bytes_in={len(body)}')

    def log_message(self, fmt, *args):  # our own log lines only
        pass


def main():
    ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    ctx.minimum_version = ssl.TLSVersion.TLSv1_2
    ctx.load_cert_chain("/pki/partner-chain.crt", "/pki/partner.key")
    httpd = ThreadingHTTPServer(ADDR, Handler)
    httpd.socket = ctx.wrap_socket(httpd.socket, server_side=True)
    log(f"partner: listening on https://{ADDR[0]}:{ADDR[1]}")
    httpd.serve_forever()


if __name__ == "__main__":
    sys.exit(main())
