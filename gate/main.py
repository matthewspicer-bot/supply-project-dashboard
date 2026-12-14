#!/usr/bin/env python3
"""Locked hand-off point: lets the Claude scheduled task fetch the finished dashboard files from the bucket, and nothing else.
GET /site/<name>  with header  Authorization: Bearer <token>.  Only the five built files are served. No writes.
GET /rec/<name>   the Recruiter Offers page's data-store files (rec/site/db_*.json, status.json), same password."""
import hmac, os, re
from http.server import BaseHTTPRequestHandler, HTTPServer
from google.cloud import storage
BUCKET = os.environ.get("BUCKET", "snorkel-supply-allocations-mirror"); TOKEN = (os.environ.get("GATE_TOKEN") or "").strip()
ALLOWED = {"dashboard.html": "text/html", "ecs.json": "application/json", "mapq.json": "application/json", "status.json": "application/json", "summary.json": "application/json"}
bkt = storage.Client().bucket(BUCKET)
class H(BaseHTTPRequestHandler):
    def do_GET(self):
        got = (self.headers.get("Authorization") or "").removeprefix("Bearer ").strip()
        if not TOKEN or len(TOKEN) < 24 or not hmac.compare_digest(got, TOKEN): self.send_response(401); self.end_headers(); return
        path = self.path.split("?")[0]
        if path.startswith("/rec/"):
            name = path.removeprefix("/rec/")
            if name != "status.json" and not re.fullmatch(r"db_[a-z0-9]+\.json", name): self.send_response(404); self.end_headers(); return
            b = bkt.blob("rec/site/" + name)
        else:
            name = path.removeprefix("/site/")
            if name not in ALLOWED and not re.fullmatch(r"db_[a-z0-9]+\.json", name): self.send_response(404); self.end_headers(); return
            b = bkt.blob("spd/site/" + name)
        if not b.exists(): self.send_response(404); self.end_headers(); return
        data = b.download_as_bytes()
        self.send_response(200); self.send_header("Content-Type", ALLOWED.get(name, "application/json")); self.send_header("Content-Length", str(len(data))); self.send_header("Cache-Control", "no-store"); self.end_headers(); self.wfile.write(data)
    def log_message(self, *a): pass
if __name__ == "__main__": HTTPServer(("0.0.0.0", int(os.environ.get("PORT", "8080"))), H).serve_forever()
