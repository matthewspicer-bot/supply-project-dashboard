#!/usr/bin/env python3
"""Tiny web wrapper so the page build can start the moment Snowflake's marker file (spd/out/_done.csv) lands in the bucket.
Cloud Storage -> Pub/Sub -> this service. Only Pub/Sub's own service account may call it. One build at a time."""
import json, os, sys
from http.server import BaseHTTPRequestHandler, HTTPServer
import main

class H(BaseHTTPRequestHandler):
    def do_POST(self):
        n = int(self.headers.get("Content-Length") or 0); body = self.rfile.read(n) if n else b""
        try: obj = (json.loads(body or b"{}").get("message", {}).get("attributes", {}) or {}).get("objectId", "")
        except Exception: obj = ""
        main.log(f"woken by {obj or 'a direct call'}")
        if obj.endswith("_pullreq.csv"):      # 12/13: the page's Refresh button asks for a fresh Airtable list before the Snowflake steps run
            try: main.pull(); main.log("Airtable list refreshed for a page refresh")
            except BaseException as e: main.log(f"Airtable pull for a page refresh failed: {e!r}")
            self.send_response(204); self.end_headers(); return
        try: main.build()
        except SystemExit as e:
            main.log(str(e))
            try: main.put("spd/site/status.json", json.dumps(dict(state="FAILED", detail=str(e))), "application/json")
            except Exception: pass
        except Exception as e: main.log(f"build crashed: {e!r}")
        self.send_response(204); self.end_headers()      # always acknowledge: a failed build must not be retried in a loop
    def do_GET(self): self.send_response(200); self.end_headers(); self.wfile.write(b"ok")
    def log_message(self, *a): pass

if __name__ == "__main__":
    HTTPServer(("0.0.0.0", int(os.environ.get("PORT", "8080"))), H).serve_forever()
