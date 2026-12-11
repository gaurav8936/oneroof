#!/usr/bin/env python3
"""LAB-2993 · a local stub of Langfuse's OTLP endpoint, a test fixture (never a real Langfuse, never real keys).

    otlp-stub.py --port 3969 --public pk-lf-stub --secret sk-lf-stub --out <dir>

Accepts only POST /api/public/otel/v1/traces with `Authorization: Basic base64(public:secret)` and a JSON body;
checks the OTLP/JSON shape (resourceSpans → scopeSpans → spans with 32-hex trace ids, 16-hex span ids, nanosecond
strings, one value per attribute) and answers 200, else 401 / 404 / 415 / 400. Every request is logged to
<out>/otlp-stub.jsonl and the totals to <out>/otlp-stub-summary.json. Stops after --max requests or on SIGTERM.
"""
import argparse, base64, json, os, re, sys
from http.server import BaseHTTPRequestHandler, HTTPServer

HEX32, HEX16 = re.compile(r'^[0-9a-f]{32}$'), re.compile(r'^[0-9a-f]{16}$')


def problems(body):
    try:
        j = json.loads(body)
    except Exception as e:
        return [f'not JSON: {e}'], 0
    out, n = [], 0
    rs = j.get('resourceSpans')
    if not isinstance(rs, list) or not rs:
        return ['no resourceSpans'], 0
    for r in rs:
        if not any(a.get('key') == 'service.name' for a in r.get('resource', {}).get('attributes', [])):
            out.append('resource without service.name')
        for ss in r.get('scopeSpans', []):
            for s in ss.get('spans', []):
                n += 1
                if not HEX32.match(s.get('traceId', '')): out.append('traceId not 32 hex')
                if not HEX16.match(s.get('spanId', '')): out.append('spanId not 16 hex')
                if 'parentSpanId' in s and not HEX16.match(s['parentSpanId']): out.append('parentSpanId not 16 hex')
                for k in ('startTimeUnixNano', 'endTimeUnixNano'):
                    if not str(s.get(k, '')).isdigit(): out.append(f'{k} not nanos')
                if not s.get('name'): out.append('span without a name')
                for a in s.get('attributes', []):
                    if len(a.get('value', {})) != 1: out.append(f"attribute {a.get('key')} without one value")
    return sorted(set(out)), n


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--port', type=int, default=3969)
    ap.add_argument('--public', required=True)
    ap.add_argument('--secret', required=True)
    ap.add_argument('--out', required=True)
    ap.add_argument('--max', type=int, default=50)
    a = ap.parse_args()
    os.makedirs(a.out, exist_ok=True)
    want = 'Basic ' + base64.b64encode(f'{a.public}:{a.secret}'.encode()).decode()
    summary = {'requests': 0, 'accepted': 0, 'spans': 0, 'statuses': {}, 'problems': []}

    class H(BaseHTTPRequestHandler):
        def log_message(self, *_):
            pass

        def do_POST(self):
            body = self.rfile.read(int(self.headers.get('Content-Length', 0)))
            status, probs, n = 200, [], 0
            if self.path != '/api/public/otel/v1/traces': status = 404
            elif self.headers.get('Authorization') != want: status = 401
            elif self.headers.get('Content-Type') != 'application/json': status = 415
            else:
                probs, n = problems(body)
                if probs: status = 400
            summary['requests'] += 1
            summary['statuses'][str(status)] = summary['statuses'].get(str(status), 0) + 1
            if status == 200: summary['accepted'] += 1; summary['spans'] += n
            summary['problems'] = sorted(set(summary['problems'] + probs))
            with open(os.path.join(a.out, 'otlp-stub.jsonl'), 'a') as f:
                f.write(json.dumps({'path': self.path, 'auth_ok': self.headers.get('Authorization') == want, 'status': status,
                                    'spans': n, 'bytes': len(body), 'problems': probs}) + '\n')
            with open(os.path.join(a.out, 'otlp-stub-summary.json'), 'w') as f:
                json.dump(summary, f, indent=1)
            text = b'{}' if status == 200 else json.dumps({'error': status, 'problems': probs}).encode()
            self.send_response(status)
            self.send_header('Content-Type', 'application/json')
            self.send_header('Content-Length', str(len(text)))
            self.end_headers()
            self.wfile.write(text)

        do_GET = lambda self: (self.send_response(404), self.end_headers())

    srv = HTTPServer(('127.0.0.1', a.port), H)
    print(f'otlp-stub on http://127.0.0.1:{a.port}', flush=True)
    while summary['requests'] < a.max:
        srv.handle_request()


if __name__ == '__main__':
    sys.exit(main())
