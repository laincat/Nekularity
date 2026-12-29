#!/usr/bin/env python3
"""Run the opt-in Swift subscription benchmark against an isolated HTTP/1.1 server."""
import argparse
import json
import os
import subprocess
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer


class Fixture(BaseHTTPRequestHandler):
    protocol_version = 'HTTP/1.1'

    def log_message(self, *args):
        pass

    def do_GET(self):
        with lock:
            if self.headers.get('Cookie') or self.headers.get('Authorization'):
                leaked.append(self.path)
        if self.path in ('/index.json', '/slow.json'):
            with lock:
                indexes.append(self.path)
            if self.path == '/slow.json':
                time.sleep(0.25)
                self.respond(503, b'')
            else:
                base = f'http://127.0.0.1:{self.server.server_port}'
                rows = [dict(name=f'Bench {i}', key=f'bench_{i}', version='1.0.0', url=f'{base}/{i}.js')
                        for i in range(100)]
                self.respond(200, json.dumps(rows).encode())
            return
        index = int(self.path.removesuffix('.js').removeprefix('/'))
        with lock:
            started.append(index)
            clients.add(self.client_address)
        time.sleep(0.12 if index in (0, 48, 92) else 0.03)
        key = 'unexpected' if index == 73 else f'bench_{index}'
        body = (f'class Bench{index} extends ComicSource {{\n'
                f' name = "Bench {index}"; key = "{key}"; version = "1.0.0"\n'
                ' search = { load: async () => ({ comics: [], maxPage: 1 }) }\n'
                '}\n//' + 'x' * 16384).encode()
        self.respond(503 if index == 31 else 200, body)
        with lock:
            finished.append(index)

    def respond(self, status, body):
        self.send_response(status)
        self.send_header('Set-Cookie', 'fixture=isolated; Path=/')
        self.send_header('Content-Length', str(len(body)))
        self.end_headers()
        self.wfile.write(body)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument('--baseline', action='store_true', help='use the serial entry API on the baseline checkout')
    mode.add_argument('--refetch', action='store_true', help='use the batch API followed by the old network reload')
    args = parser.parse_args()
    command = ['swift', 'test', '--filter', 'subscriptionLoopbackBenchmark']
    if args.baseline:
        command.extend(['-Xswiftc', '-DNK_SUBSCRIPTION_BASELINE'])
    elif args.refetch:
        command.extend(['-Xswiftc', '-DNK_SUBSCRIPTION_REFETCH'])
    lock = threading.Lock()
    started, finished, clients, leaked, indexes = [], [], set(), [], []
    with ThreadingHTTPServer(('127.0.0.1', 0), Fixture) as server:
        threading.Thread(target=server.serve_forever, daemon=True).start()
        try:
            subprocess.run(command, env=dict(os.environ, NK_SUBSCRIPTION_PORT=str(server.server_port)), check=True)
        finally:
            server.shutdown()
    print(f'initial_indexes=2 trailing_indexes={len(indexes)-2} scripts={len(started)} '
          f'script_connections={len(clients)} credentials={len(leaked)} '
          f'out_of_order={finished != sorted(finished)}')
    assert sorted(started) == sorted(finished) == list(range(100)) and not leaked
    assert indexes == ['/index.json', '/slow.json'] * (2 if args.baseline or args.refetch else 1)
