"""Mock partner API (api.partner.example, 203.0.113.200:443).

Synthetic data only. Logs who connected, so the lab can show the NAT's public
address (203.0.113.10) arriving here instead of the app server's private address.

Failure switches: files in /switch (written by `lab break`, removed by `lab fix`), read on every request,
so a switch takes effect immediately and the same switch always gives the same symptom.
  /switch/slow   contains a number of seconds: wait that long before answering
  /switch/fail   answer 500
  /switch/reset  close the connection with SO_LINGER 0, so the kernel sends a real TCP RST (no response)
"""
import json
import os
import socket
import ssl
import struct
import sys
import time
import uuid
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

ADDR = ("203.0.113.200", 443)


SWITCH = "/switch"


def switch(name):
    path = os.path.join(SWITCH, name)
    if not os.path.exists(path):
        return None
    with open(path) as f:
        return f.read().strip() or "on"


def log(msg):  # one write per line, so lines from concurrent requests never merge
    now = time.time()
    sys.stdout.write(time.strftime("%H:%M:%S", time.gmtime(now)) + f".{int(now * 1000) % 1000:03d} " + msg + "\n")
    sys.stdout.flush()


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
        src, port = self.client_address[:2]
        key = self.headers.get("Idempotency-Key", "-")
        key = f'{key} traceparent={self.headers.get("traceparent", "-")}'
        if switch("reset"):
            log(f'partner: from {src}:{port} "POST /v1/charge" -> RESET (switch) idempotency_key={key}')
            self.connection.setsockopt(socket.SOL_SOCKET, socket.SO_LINGER, struct.pack("ii", 1, 0))
            self.connection.close()
            self.close_connection = True
            return
        slow = switch("slow")
        if slow:
            log(f'partner: from {src}:{port} "POST /v1/charge" waiting {slow}s (switch) idempotency_key={key}')
            time.sleep(float(slow))
        if switch("fail"):
            self._send(500, {"status": "error", "error": "partner unavailable"})
            log(f'partner: from {src}:{port} "POST /v1/charge" 500 (switch) idempotency_key={key}')
            return
        ref = "ptr_" + uuid.uuid4().hex[:12]
        self._send(200, {"status": "approved", "partner_ref": ref})
        log(f'partner: from {src}:{port} "POST /v1/charge" 200 partner_ref={ref} '
            f'idempotency_key={key} bytes_in={len(body)}')

    def finish(self):  # after a deliberate reset the socket is already closed
        try:
            super().finish()
        except OSError:
            pass

    def log_message(self, fmt, *args):  # our own log lines only
        pass


class TLSServer(ThreadingHTTPServer):
    """TLS handshake in each connection's own thread, so one slow or idle client can't block the others."""
    daemon_threads = True

    def finish_request(self, request, client_address):
        request.settimeout(30)
        try:
            tls = self.ctx.wrap_socket(request, server_side=True)
        except (ssl.SSLError, OSError):
            return
        self.RequestHandlerClass(tls, client_address, self)


def main():
    ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    ctx.minimum_version = ssl.TLSVersion.TLSv1_2
    ctx.load_cert_chain("/pki/partner-chain.crt", "/pki/partner.key")
    httpd = TLSServer(ADDR, Handler)
    httpd.ctx = ctx
    log(f"partner: listening on https://{ADDR[0]}:{ADDR[1]}")
    httpd.serve_forever()


if __name__ == "__main__":
    sys.exit(main())
