import json
import subprocess
from http.server import BaseHTTPRequestHandler, HTTPServer
from pathlib import Path
from tempfile import TemporaryDirectory
from threading import Thread

class Server(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def reply(self, data, mime='application/json', status=200):
        self.send_response(status)
        self.send_header('Mcp-Session-Id', 'local-test')
        self.send_header('Content-Type', mime)
        self.send_header('Content-Length', str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def do_GET(self):
        if self.path == '/output':
            return self.reply(b'aGVsbG8=\nd29ybGQ=\n','text/plain')
        assert self.path == '/config'
        assert self.headers['Authorization'] == 'Bearer test-key'
        self.reply(b'[general]\nsecret = dummy\n[filter_local]\nfinal, proxy\n[mitm]\nsecret = dummy', 'text/plain')

    def do_POST(self):
        assert self.path == '/mcp'
        assert self.headers['Authorization'] == 'Bearer test-key'
        req = json.loads(self.rfile.read(int(self.headers['Content-Length'])))
        method = req['method']
        if method != 'initialize':
            assert self.headers['Mcp-Session-Id'] == 'local-test'
        if method == 'initialize':
            result = {'protocolVersion':'2025-06-18'}
        elif method == 'notifications/initialized':
            return self.reply(b'',status=202)
        elif method == 'tools/list':
            result = {'tools':[{'name':'list_active_connections'}, {'name':'get_state'}, {'name':'get_configuration'}, {'name':'get_overview'}, {'name':'get_traffic'}, {'name':'list_policies'}, {'name':'list_request_logs','inputSchema':{'required':['kind'],'properties':{'kind':{'enum':['tcp','udp','dns_reject','engine']},'cursor':{'type':'string'}}}},
                {'name':'get_request_log','inputSchema':{'required':['id','kind'],'properties':{'id':{'type':'integer'},'kind':{'type':'string'}}}},
                {'name':'list_http_capture_sessions'},
                {'name':'list_http_captures','inputSchema':{'required':[],'properties':{'session':{'type':'string'}}}},
                {'name':'get_http_capture','inputSchema':{'required':['id'],'properties':{'session':{'type':'string'},'id':{'type':'integer'}}}}]}
            result['tools'] += [{'name': t} for t in (
                'select_policy', 'test_latency', 'dns_query', 'clear_dns_cache', 'get_dns_cache',
                'run_script', 'run_task', 'stop_js_engine', 'list_js_engines', 'get_engine_log',
                'get_tunnel_log', 'tailscale_status', 'tailscale_ping', 'get_resource')]
        elif req['params']['name'] == 'select_policy':
            assert req['params']['arguments'] == {'policy':'Media','target':'Demo'}
            self.server.choice = 'Demo'
            result = {'structuredContent':{'selected':'Demo','previous':'Proxy'}}
        elif req['params']['name'] == 'test_latency':
            assert req['params']['arguments'] == {'servers':['Demo']}
            result = {'structuredContent':{'results':[{'server':'Demo','handshake_milliseconds':14,'total_milliseconds':52}]}}
        elif req['params']['name'] == 'get_dns_cache':
            args = req['params']['arguments']
            assert args['family'] == 'ipv4'
            result = {'structuredContent':{'records':[{'domain':'example.test','ttl':123,'addresses':['192.0.2.1']}]}}
            if 'cursor' not in args:
                result['structuredContent']['next_cursor'] = 'second'
        elif req['params']['name'] == 'dns_query':
            assert req['params']['arguments'] == {'domain':'example.test','type':'A'}
            result = {'structuredContent':{'addresses':['192.0.2.1']}}
        elif req['params']['name'] in ('run_script', 'run_task', 'stop_js_engine', 'clear_dns_cache','tailscale_ping'):
            args = {'run_script':{'script':'$done();'}, 'run_task':{'path':'test.js'},
                    'stop_js_engine':{'engine_identifier':'engine-9'}, 'clear_dns_cache':{},
                    'tailscale_ping':{'address':'100.64.0.1'}}
            assert req['params']['arguments'] == args[req['params']['name']]
            result = {'structuredContent':{'engine_index':9,'engine_identifier':'engine-9'}}
        elif req['params']['name'] in ('get_engine_log','get_tunnel_log','get_resource'):
            result = {'content':[{'type':'resource_link','uri':f'http://127.0.0.1:{self.server.server_port}/output'}]}
        elif req['params']['name'] in ('list_js_engines','tailscale_status'):
            result = {'structuredContent':{'peers':[], 'engines':[{'engine_index':9,'engine_identifier':'engine-9'}]}}
        elif req['params']['name'] == 'get_overview':
            result = {'structuredContent':{'vpn':{'running':True,'mode':'filter','uptime_seconds':600}, 'memory_bytes':1024000}}
        elif req['params']['name'] == 'get_traffic':
            result = {'structuredContent':{'total':1,'traffic':[{'name':'direct','type':'tcp','rx_current_rate':1024,'tx_current_rate':512,'rx_transfer':1536000,'tx_transfer':66000}]}}
        elif req['params']['name'] == 'list_policies':
            result = {'structuredContent':{'total':1,'policies':[{'name':'Media','route':['Media',getattr(self.server,'choice','Proxy'),'Test'],'type':'static','selectable':['Proxy','Demo']}]}}
        elif req['params']['name'] == 'list_request_logs':
            assert req['params']['arguments']['kind'] in ('tcp','udp')
            if 'cursor' in req['params']['arguments']:
                assert req['params']['arguments']['cursor']=='page2'
                result = {'structuredContent':{'logs':[{'id':5,'name':'Next'}]}}
            else:
                result = {'structuredContent':{'logs':[{'id':4,'name':'Today'}],'next_cursor':'page2'}}
        elif req['params']['name'] == 'get_request_log':
            assert req['params']['arguments']=={'id':4,'kind':'tcp'}
            result = {'content':[{'type':'text','text':'GET /test HTTP/1.1'}]}
        elif req['params']['name'] == 'list_http_capture_sessions':
            result = {'structuredContent':{'sessions':[{'id':'s123','name':'test'}]}}
        elif req['params']['name'] == 'list_http_captures':
            assert req['params']['arguments']=={'session':'s123'}
            result = {'structuredContent':{'captures':[{'id':7,'url':'https://example.test/api?key=hidden','method':'POST','status':200}]}}
        elif req['params']['name'] == 'get_http_capture':
            assert req['params']['arguments']=={'session':'s123','id':7}
            result = {'structuredContent':{'request':{'body':'hello'},'response':{'body':{'message':'world','token':'test-placeholder'}}}}
        elif req['params']['name'] == 'list_active_connections':
            if 'cursor' in req['params']['arguments']:
                assert req['params']['arguments']['cursor']=='c2'
                result = {'structuredContent':{'connections':[{'host':'other.test','policy_route':['Media','Proxy']}]}}
            else:
                result = {'structuredContent':{'connections':[{'host':'test.example:443','policy':'DIRECT'}],'next_cursor':'c2'}}
        elif req['params']['name'] == 'get_configuration':
            result = {'content':[{'type':'resource_link','uri':f'http://127.0.0.1:{self.server.server_port}/config'}]}
        else:
            raise AssertionError(method)
        data = json.dumps({'jsonrpc':'2.0','id':req['id'],'result':result}).encode()
        if method == 'tools/list':
            return self.reply(b'event: message\ndata: '+data+b'\n\n','text/event-stream')
        self.reply(data)

root = Path(__file__).resolve().parents[1]
with TemporaryDirectory() as temp, HTTPServer(('127.0.0.1',0),Server) as http:
    Thread(target=http.serve_forever,daemon=True).start()
    app = Path(temp)/'App.swift'
    app.write_text((root/'Sources/App.swift').read_text().replace('@main struct VQDeck', 'struct VQDeck'))
    files = [f for f in (root/'Sources').glob('*.swift') if f.name != 'App.swift']
    binary = Path(temp)/'check'
    subprocess.run(['swiftc','-target','arm64-apple-macos14.0',*files,app,root/'Tests/Checks.swift','-o',binary],check=True)
    subprocess.run([binary,f'http://127.0.0.1:{http.server_port}/mcp'],check=True)
    http.shutdown()
