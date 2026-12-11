"""Region B's app server (10.1.1.10:8080): a minimal service so region A can reach something across the link."""
import json
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer


class H(BaseHTTPRequestHandler):
    def do_GET(self):
        out = json.dumps({"status": "ok", "region": "B", "served_by": "app-b", "from": self.client_address[0]}).encode()
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(out)))
        self.end_headers()
        self.wfile.write(out)

    def log_message(self, fmt, *args):
        pass


ThreadingHTTPServer(("10.1.1.10", 8080), H).serve_forever()
