#!/usr/bin/env python3
"""Statistics-only Docker API gateway for Beszel 0.21.2; Unix socket activation.

Only this hardened service can open Docker's root-equivalent socket. Agents get
filtered metrics, never the raw socket, inspect data, logs, labels, or commands.
Uses the inherited /run/beszel-docker-metrics.sock and logs counts and warnings to stderr.
Writes no files and changes no Docker state. No request or response bodies,
credentials, or container IDs are logged.
"""
import http.client
import http.server
import ipaddress
import json
import logging
import os
import re
import socket
import socketserver
import threading
from urllib.parse import parse_qs, urlsplit

DOCKER_SOCKET = '/var/run/docker.sock'
MAX_BODY = 2 * 1024 * 1024
MAX_CONTAINERS = 1024
ID = re.compile(r'[a-f0-9]{12,64}\Z')
NAME = re.compile(r'/[A-Za-z0-9][A-Za-z0-9_.-]{0,254}\Z')
IMAGE = re.compile(r'[A-Za-z0-9_./:@-]{1,512}\Z')


def number(value):
    return value if type(value) is int and 0 <= value < 2**64 else 0


def text(value, limit=200):
    return value if isinstance(value, str) and len(value) <= limit and value.isprintable() else ''


def mapping(value):
    return value if isinstance(value, dict) else {}


def route(method, target, headers):
    if method not in ('GET', 'HEAD'):
        return None
    if len(target) > 2048 or 'Transfer-Encoding' in headers or 'Expect' in headers:
        return None
    if hasattr(headers, 'get_all') and len(headers.get_all('Content-Length', [])) > 1:
        return None
    if headers.get('Content-Length', '0') != '0':
        return None
    url = urlsplit(target)
    if url.scheme or url.netloc or url.fragment or '%' in target or not url.path.startswith('/'):
        return None
    if method == 'HEAD':
        return ('ping', '/_ping') if target == '/_ping' else None
    if target in ('/_ping', '/version', '/info', '/containers/json'):
        return ({'/_ping': 'ping', '/version': 'version', '/info': 'info', '/containers/json': 'list'}[target], target)
    match = re.fullmatch(r'/containers/([a-f0-9]{12,64})/stats', url.path)
    if match:
        query = parse_qs(url.query, keep_blank_values=True, strict_parsing=True)
        if query == {'stream': ['0'], 'one-shot': ['1']}:
            return 'stats', f'/containers/{match[1]}/stats?stream=0&one-shot=1'
    return None


def filter_response(kind, data):
    if kind == 'version':
        return {'Version': text(data.get('Version'), 64), 'Components': [
            {'Name': text(component.get('Name'), 64)}
            for component in data.get('Components', [])[:32] if isinstance(component, dict)
        ]}
    if kind == 'info':
        return {'OperatingSystem': text(data.get('OperatingSystem')), 'KernelVersion': text(data.get('KernelVersion')),
                'NCPU': number(data.get('NCPU')), 'MemTotal': number(data.get('MemTotal'))}
    if kind == 'list':
        if not isinstance(data, list) or len(data) > MAX_CONTAINERS:
            raise ValueError('invalid container list')
        result = []
        for item in data:
            if not isinstance(item, dict) or not isinstance(item.get('Id'), str) or not ID.fullmatch(item['Id']):
                continue
            names = [name for name in item.get('Names', [])[:16] if isinstance(name, str) and NAME.fullmatch(name)]
            if not names:
                continue
            image = item.get('Image', '')
            ports = []
            for port in item.get('Ports', [])[:128]:
                try:
                    address = str(ipaddress.ip_address(port.get('IP', '')))
                    published = number(port.get('PublicPort'))
                    if 0 < published < 65536:
                        ports.append({'IP': address, 'PublicPort': published})
                except ValueError:
                    continue
            result.append({'Id': item['Id'], 'Names': names, 'State': text(item.get('State'), 32),
                           'Status': text(item.get('Status')), 'Image': image if isinstance(image, str) and IMAGE.fullmatch(image) else '',
                           'Health': {'Status': text(mapping(item.get('Health')).get('Status'), 32)}, 'Ports': ports})
        return result
    if kind == 'stats':
        cpu, memory = mapping(data.get('cpu_stats')), mapping(data.get('memory_stats'))
        return {'read': text(data.get('read'), 64), 'num_procs': number(data.get('num_procs')),
                'cpu_stats': {'cpu_usage': {'total_usage': number(mapping(cpu.get('cpu_usage')).get('total_usage'))},
                              'system_cpu_usage': number(cpu.get('system_cpu_usage')), 'online_cpus': number(cpu.get('online_cpus'))},
                'memory_stats': {'usage': number(memory.get('usage')), 'privateworkingset': number(memory.get('privateworkingset')),
                                 'stats': {key: number(mapping(memory.get('stats')).get(key)) for key in ('cache', 'inactive_file')}},
                'networks': {name: {'rx_bytes': number(values.get('rx_bytes')), 'tx_bytes': number(values.get('tx_bytes'))}
                             for name, values in mapping(data.get('networks')).items()
                             if re.fullmatch(r'[A-Za-z0-9_.:-]{1,64}', name)}}
    raise ValueError('unsupported response')


class DockerConnection(http.client.HTTPConnection):
    def __init__(self, socket_path):
        super().__init__('localhost', timeout=4)
        self.socket_path = socket_path

    def connect(self):
        self.sock = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        self.sock.settimeout(self.timeout)
        self.sock.connect(self.socket_path)


class Handler(http.server.BaseHTTPRequestHandler):
    protocol_version = 'HTTP/1.0'
    server_version = 'BeszelMetrics'
    sys_version = ''

    def setup(self):
        super().setup()
        self.connection.settimeout(5)

    def log_message(self, *_):
        pass

    def reply(self, status, body=b'', content_type='application/json'):
        self.close_connection = True
        self.send_response(status)
        self.send_header('Content-Type', content_type)
        self.send_header('Content-Length', str(len(body)))
        self.send_header('Connection', 'close')
        self.end_headers()
        if self.command != 'HEAD':
            self.wfile.write(body)

    def dispatch(self):
        try:
            allowed = route(self.command, self.path, self.headers)
        except (ValueError, TypeError):
            allowed = None
        if allowed is None:
            self.server.denied += 1
            self.reply(403, b'{"message":"Forbidden"}')
            return
        kind, upstream_path = allowed
        connection = DockerConnection(self.server.docker_socket)
        try:
            connection.request(self.command, upstream_path, headers={'Connection': 'close'})
            response = connection.getresponse()
            raw = response.read(MAX_BODY + 1)
            if len(raw) > MAX_BODY or response.status != 200:
                self.reply(502, b'{"message":"Metrics unavailable"}')
                return
            if kind == 'ping':
                self.reply(200, b'OK', 'text/plain')
                return
            data = json.loads(raw, parse_constant=lambda _: (_ for _ in ()).throw(ValueError('non-finite JSON')))
            filtered = filter_response(kind, data)
            body = json.dumps(filtered, allow_nan=False, separators=(',', ':')).encode()
            if kind == 'stats':
                self.server.stats_count += 1
            elif kind == 'list':
                logging.info('containers=%d stats_served=%d denied=%d', len(filtered), self.server.stats_count, self.server.denied)
            self.reply(200, body)
        except (OSError, ValueError, TypeError, KeyError, AttributeError, http.client.HTTPException):
            logging.warning('metrics request failed kind=%s', kind)
            self.reply(502, b'{"message":"Metrics unavailable"}')
        finally:
            connection.close()

    do_GET = do_HEAD = do_POST = do_PUT = do_DELETE = do_PATCH = do_OPTIONS = do_CONNECT = do_TRACE = dispatch


class Server(socketserver.ThreadingMixIn, socketserver.UnixStreamServer):
    daemon_threads = True
    request_queue_size = 16
    block_on_close = False

    def __init__(self, address, docker_socket=DOCKER_SOCKET, activated=None):
        super().__init__(address, Handler, bind_and_activate=activated is None)
        if activated is not None:
            self.socket.close()
            self.socket = activated
        self.docker_socket = docker_socket
        self.workers = threading.BoundedSemaphore(8)
        self.stats_count = 0
        self.denied = 0

    def process_request(self, request, client_address):
        if not self.workers.acquire(timeout=0.2):
            request.close()
            return
        try:
            super().process_request(request, client_address)
        except BaseException:
            self.workers.release()
            raise

    def process_request_thread(self, request, client_address):
        try:
            super().process_request_thread(request, client_address)
        finally:
            self.workers.release()

    def handle_error(self, *_):
        logging.warning('local request interrupted')


if __name__ == '__main__':
    logging.basicConfig(level=logging.INFO, format='%(levelname)s %(message)s')
    if os.environ.get('LISTEN_FDS') != '1' or os.environ.get('LISTEN_PID') != str(os.getpid()):
        raise SystemExit('Use systemd socket activation')
    inherited = socket.socket(fileno=3)
    if inherited.family != socket.AF_UNIX:
        raise SystemExit('Unix socket required')
    with Server('/run/beszel-docker-metrics.sock', activated=inherited) as server:
        logging.info('statistics-only Docker gateway ready')
        server.serve_forever()
