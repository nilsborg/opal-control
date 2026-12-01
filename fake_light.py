"""Simulated Elgato light for testing: python3 fake_light.py"""
import json, subprocess
from http.server import BaseHTTPRequestHandler, HTTPServer
state = {"on": 1, "brightness": 40, "temperature": 213}
class H(BaseHTTPRequestHandler):
    def reply(self):
        b = json.dumps({"numberOfLights": 1, "lights": [state]}).encode()
        self.send_response(200); self.send_header("Content-Length", str(len(b))); self.end_headers(); self.wfile.write(b)
    do_GET = reply
    def do_PUT(self):
        new = json.loads(self.rfile.read(int(self.headers["Content-Length"])))["lights"][0]
        state.update(new); print("PUT", new, flush=True); self.reply()
    def log_message(self, *a): pass
p = subprocess.Popen(["dns-sd", "-R", "Fake Key Light", "_elg._tcp", "local", "9123"], stdout=subprocess.DEVNULL)
try: HTTPServer(("", 9123), H).serve_forever()
finally: p.terminate()
