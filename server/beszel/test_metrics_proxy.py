"""Integration/security tests against a fake Docker Unix socket; no real containers.
Creates docker.sock and metrics.sock in a temporary bm-* directory and removes it on teardown.
Importing the gateway can write __pycache__/metrics_proxy.*.pyc beside the tests."""
import http.client
import http.server
import importlib.util
import json
from pathlib import Path
import socket
import socketserver
import tempfile
import threading
import unittest

spec = importlib.util.spec_from_file_location('metrics_proxy', Path(__file__).with_name('metrics_proxy.py'))
proxy = importlib.util.module_from_spec(spec)
spec.loader.exec_module(proxy)
CONTAINER = 'a' * 64
SENTINEL = 'DUMMY_PRIVATE_CONFIGURATION_MUST_NOT_PASS'


class FakeDocker(http.server.BaseHTTPRequestHandler):
    def log_message(self, *_):
        pass

    def do_GET(self):
        self.server.requests.append((self.command, self.path))
        if self.path == '/containers/json':
            body = [{'Id': CONTAINER, 'Names': ['/test-container'], 'Status': 'Up 3 hours (healthy)',
                     'State': 'running', 'Image': 'example/test:1.0', 'Health': {'Status': 'healthy'},
                     'Ports': [{'IP': '127.0.0.1', 'PublicPort': 8090, 'PrivatePort': 8090}],
                     'Labels': {'credentials': SENTINEL}, 'Command': SENTINEL, 'Mounts': [SENTINEL],
                     'HostConfig': {'sensitive': SENTINEL}}]
        elif self.path == '/version':
            body = {'Version': '29.9.2', 'Components': [{'Name': 'Engine', 'Details': SENTINEL}], 'Sensitive': SENTINEL}
        elif self.path == '/info':
            body = {'OperatingSystem': 'Ubuntu 24.04', 'KernelVersion': '6.18', 'NCPU': 4,
                    'MemTotal': 6000000000, 'RegistryConfig': SENTINEL, 'Name': SENTINEL}
        elif self.path.endswith('/stats?stream=0&one-shot=1'):
            body = {'read': '2026-10-30T03:00:00Z', 'cpu_stats': {'cpu_usage': {'total_usage': 123},
                    'system_cpu_usage': 456, 'online_cpus': 4}, 'memory_stats': {'usage': 2048,
                    'stats': {'inactive_file': 128, 'cache': 256}}, 'networks': {'eth0': {'rx_bytes': 100, 'tx_bytes': 200}},
                    'Config': {'Env': [SENTINEL]}, 'unexpected': SENTINEL}
        elif self.path == '/_ping':
            self.send_response(200)
            self.end_headers()
            self.wfile.write(b'OK')
            return
        else:
            self.send_response(500)
            self.end_headers()
            self.wfile.write(SENTINEL.encode())
            return
        self.send_response(200)
        self.send_header('Content-Type', 'application/json')
        self.end_headers()
        self.wfile.write(json.dumps(body).encode())

    def do_HEAD(self):
        self.server.requests.append((self.command, self.path))
        self.send_response(200)
        self.end_headers()

    def do_POST(self):
        self.server.requests.append((self.command, self.path))
        self.send_response(500)
        self.end_headers()


class FakeServer(socketserver.ThreadingMixIn, socketserver.UnixStreamServer):
    daemon_threads = True


class GatewayTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.temp = tempfile.TemporaryDirectory(prefix='bm-')
        cls.upstream = str(Path(cls.temp.name) / 'docker.sock')
        cls.gateway = str(Path(cls.temp.name) / 'metrics.sock')
        cls.docker = FakeServer(cls.upstream, FakeDocker)
        cls.docker.requests = []
        cls.proxy = proxy.Server(cls.gateway, docker_socket=cls.upstream)
        cls.threads = [threading.Thread(target=s.serve_forever, daemon=True) for s in (cls.docker, cls.proxy)]
        for thread in cls.threads:
            thread.start()

    @classmethod
    def tearDownClass(cls):
        for server in (cls.proxy, cls.docker):
            server.shutdown()
            server.server_close()
        cls.temp.cleanup()

    def request(self, method, path, body=None, headers=None):
        connection = proxy.DockerConnection(self.gateway)
        try:
            connection.request(method, path, body=body, headers=headers or {})
            response = connection.getresponse()
            return response.status, response.read()
        finally:
            connection.close()

    def test_container_list_strips_private_metadata(self):
        status, body = self.request('GET', '/containers/json')
        self.assertEqual(status, 200)
        self.assertNotIn(SENTINEL.encode(), body)
        item = json.loads(body)[0]
        self.assertEqual(set(item), {'Id', 'Names', 'State', 'Status', 'Image', 'Health', 'Ports'})
        self.assertEqual(item['Names'], ['/test-container'])
        self.assertEqual(item['Health']['Status'], 'healthy')
        self.assertEqual(item['Ports'], [{'IP': '127.0.0.1', 'PublicPort': 8090}])

    def test_stats_keep_required_numeric_fields_only(self):
        status, body = self.request('GET', f'/containers/{CONTAINER[:12]}/stats?stream=0&one-shot=1')
        self.assertEqual(status, 200)
        self.assertNotIn(SENTINEL.encode(), body)
        stats = json.loads(body)
        self.assertEqual(stats['cpu_stats']['cpu_usage']['total_usage'], 123)
        self.assertEqual(stats['memory_stats']['stats']['inactive_file'], 128)
        self.assertEqual(stats['networks']['eth0'], {'rx_bytes': 100, 'tx_bytes': 200})
        self.assertEqual(set(stats), {'read', 'num_procs', 'cpu_stats', 'memory_stats', 'networks'})

    def test_version_and_info_strip_other_fields(self):
        for path, keys in [('/version', {'Version', 'Components'}),
                           ('/info', {'OperatingSystem', 'KernelVersion', 'NCPU', 'MemTotal'})]:
            with self.subTest(path=path):
                status, body = self.request('GET', path)
                self.assertEqual(status, 200)
                self.assertNotIn(SENTINEL.encode(), body)
                self.assertEqual(set(json.loads(body)), keys)

    def test_ping(self):
        self.assertEqual(self.request('GET', '/_ping'), (200, b'OK'))
        self.assertEqual(self.request('HEAD', '/_ping'), (200, b''))

    def test_sensitive_reads_and_unsafe_paths_never_reach_docker(self):
        denied = [f'/containers/{CONTAINER}/json', f'/containers/{CONTAINER}/logs?stdout=1',
                  f'/containers/{CONTAINER}/archive?path=/etc', f'/containers/{CONTAINER}/export',
                  '/images/json', '/images/test/json', '/distribution/test/json', '/events', '/secrets',
                  '/containers/json?all=1', '/containers/json?', '/containers/json#fragment',
                  'http://elsewhere/containers/json', '//elsewhere/containers/json',
                  '/containers/%2e%2e/json', '/v1.52/containers/json',
                  f'/containers/{CONTAINER}/stats?stream=1&one-shot=1',
                  f'/containers/{CONTAINER}/stats?stream=0&stream=1&one-shot=1',
                  f'/containers/{CONTAINER}/stats?stream=0&one-shot=1&extra=1',
                  '/containers/not-an-id/stats?stream=0&one-shot=1']
        # Trailing '?' is semantically an empty query, but isn't an exact allowed route.
        for path in denied:
            with self.subTest(path=path):
                before = len(self.docker.requests)
                status, _ = self.request('GET', path)
                self.assertEqual(status, 403)
                self.assertEqual(len(self.docker.requests), before)

    def test_write_methods_and_bodies_never_reach_docker(self):
        for method in ('POST', 'PUT', 'DELETE', 'PATCH', 'OPTIONS', 'CONNECT', 'TRACE'):
            with self.subTest(method=method):
                before = len(self.docker.requests)
                self.assertEqual(self.request(method, '/containers/json')[0], 403)
                self.assertEqual(len(self.docker.requests), before)
        self.assertEqual(self.request('GET', '/containers/json', body=b'not-forwarded')[0], 403)
        self.assertIsNone(proxy.route('GET', '/version', {'Transfer-Encoding': ''}))
        self.assertIsNone(proxy.route('GET', '/version', {'Expect': ''}))

    def test_missing_optional_metrics_and_invalid_values(self):
        result = proxy.filter_response('stats', {'read': '2026-10-30T03:00:00Z', 'cpu_stats': None,
                                               'memory_stats': None, 'networks': None})
        self.assertEqual(result['memory_stats']['usage'], 0)
        self.assertEqual(result['networks'], {})
        for value in (-1, True, float('inf'), 2**64, '123'):
            self.assertEqual(proxy.number(value), 0)

    def test_upstream_unavailable_returns_generic_error(self):
        previous = self.proxy.docker_socket
        self.proxy.docker_socket = str(Path(self.temp.name) / 'not-present.sock')
        try:
            status, body = self.request('GET', '/version')
            self.assertEqual(status, 502)
            self.assertEqual(body, b'{"message":"Metrics unavailable"}')
        finally:
            self.proxy.docker_socket = previous


if __name__ == '__main__':
    unittest.main(verbosity=2)
