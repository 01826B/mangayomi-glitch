from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import base64
import json
import threading
import time

counts, finished = {}, {}
lock = threading.Lock()
png = base64.b64decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=')

class Handler(BaseHTTPRequestHandler):
    def do_GET(self):
        if self.path in ('/stats', '/details'):
            with lock:
                value = dict(counts) if self.path == '/stats' else {'started': dict(counts), 'finished': dict(finished)}
            data = json.dumps(value).encode()
            self.send_response(200)
            self.send_header('Content-Length', str(len(data)))
            self.end_headers()
            self.wfile.write(data)
            return
        with lock:
            counts[self.path] = attempt = counts.get(self.path, 0) + 1
        status = 403 if self.headers.get('X-Glitch-Test') != 'present' or self.path == '/forbidden' else 503 if self.path == '/retry' and attempt == 1 else 200
        slow = self.path.startswith('/slow')
        content = self.headers.get('X-Glitch-Content')
        body = (b'\x00\x00\x00\x18ftypisom' + b'video') if content == 'video' else png
        data = body + bytes(1024 * 1024) if slow else body
        if status != 200:
            data = b'error'
        self.send_response(status)
        self.send_header('Content-Length', str(len(data)))
        self.send_header('Content-Type', 'video/mp4' if content == 'video' else 'image/png')
        self.send_header('Cache-Control', 'no-store')
        self.end_headers()
        try:
            for offset in range(0, len(data), 8192):
                self.wfile.write(data[offset:offset + 8192])
                self.wfile.flush()
                if slow:
                    time.sleep(.05)
            with lock:
                finished[self.path] = finished.get(self.path, 0) + 1
        except (BrokenPipeError, ConnectionResetError):
            pass

if __name__ == '__main__':
    ThreadingHTTPServer(('127.0.0.1', 18744), Handler).serve_forever()
