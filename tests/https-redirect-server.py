# Test helper: an http port that sends everything to https (like a VPS Apache set up that way),
# and an https port with a self-signed certificate serving a folder.
#   python3 -I tests/https-redirect-server.py FOLDER HTTP_PORT HTTPS_PORT CERT KEY
import functools, http.server, ssl, sys, threading
folder, hp, sp, cert, key = sys.argv[1], int(sys.argv[2]), int(sys.argv[3]), sys.argv[4], sys.argv[5]
class Redir(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        self.send_response(301)
        self.send_header('Location', 'https://127.0.0.1:%d%s' % (sp, self.path))
        self.end_headers()
    def log_message(self, *a): pass
class Quiet(http.server.SimpleHTTPRequestHandler):
    def log_message(self, *a): pass
s = http.server.ThreadingHTTPServer(('127.0.0.1', sp), functools.partial(Quiet, directory=folder))
ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER); ctx.load_cert_chain(cert, key)
s.socket = ctx.wrap_socket(s.socket, server_side=True)
threading.Thread(target=s.serve_forever, daemon=True).start()
http.server.ThreadingHTTPServer(('127.0.0.1', hp), Redir).serve_forever()
