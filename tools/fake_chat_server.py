"""Fake chat site for testing a tab-marker content script offline.

Usage: python tools/fake_chat_server.py chrome-extension   -> http://127.0.0.1:8765/test.html
The page loads <ext>/marker.js, and its Send button streams a fake reply from a .../completion
endpoint for 5 s and renames the tab title midway. Adapt the endpoint and selectors for other sites."""
import http.server, socketserver, sys, time, pathlib

EXT = pathlib.Path(sys.argv[1])
PAGE = b"""<!doctype html><html><head><title>Fake chat - Claude</title>
<script src="/marker.js"></script></head><body>
<button id="send" onclick="send()">Send</button><div id="out"></div>
<script>
async function send() {
  const stop = document.createElement('button'); stop.setAttribute('aria-label','Stop response'); stop.textContent='stop';
  document.body.appendChild(stop);
  const r = await fetch('/api/organizations/o/chat_conversations/c/completion', {method:'POST'});
  const rd = r.body.getReader(); const dec = new TextDecoder();
  setTimeout(() => { document.title = 'Renamed chat - Claude'; }, 1500);
  for (;;) { const {done, value} = await rd.read(); if (done) break; out.textContent += dec.decode(value); }
  stop.remove();
}
</script></body></html>"""

class H(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    def log_message(self, *a): pass
    def do_GET(self):
        if self.path == "/marker.js":
            body = (EXT / "marker.js").read_bytes(); ctype = "text/javascript"
        else:
            body = PAGE; ctype = "text/html"
        self.send_response(200); self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(body))); self.end_headers(); self.wfile.write(body)
    def do_POST(self):
        self.send_response(200); self.send_header("Content-Type", "text/event-stream")
        self.send_header("Transfer-Encoding", "chunked"); self.end_headers()
        for i in range(5):
            chunk = f"token{i} ".encode()
            self.wfile.write(b"%x\r\n%s\r\n" % (len(chunk), chunk)); self.wfile.flush(); time.sleep(1)
        self.wfile.write(b"0\r\n\r\n"); self.wfile.flush()

socketserver.ThreadingTCPServer.allow_reuse_address = True
with socketserver.ThreadingTCPServer(("127.0.0.1", 8765), H) as s:
    s.serve_forever()
