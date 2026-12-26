#!/usr/bin/env python3
"""Single-owner Web Push notification service. No platform credentials or media fetching."""
import argparse, base64, concurrent.futures, http.cookies, json, mimetypes, os, pathlib
import secrets, threading, time, urllib.parse
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from py_vapid import Vapid
from pywebpush import webpush, WebPushException
from cryptography.hazmat.primitives.serialization import Encoding, PublicFormat
from state import State
from platforms import status, room_id, HOSTS

PREFIX='/qiliu-notify/'
ORIGIN=os.environ.get('QILIU_NOTIFY_ORIGIN','https://notify.example.org').rstrip('/')
STATIC=pathlib.Path(__file__).parent/'static'
def b64(b): return base64.urlsafe_b64encode(b).decode().rstrip('=')
def unb64(v): return base64.b64decode(v+'='*(-len(v)%4),altchars=b'-_',validate=True)
def validate_push(sub):
    if not isinstance(sub,dict): raise ValueError('invalid subscription')
    endpoint=sub.get('endpoint')
    if not isinstance(endpoint,str) or len(endpoint)>1800: raise ValueError('invalid endpoint')
    p=urllib.parse.urlsplit(endpoint)
    if p.scheme!='https' or not p.hostname or not (p.hostname=='web.push.apple.com' or p.hostname.endswith('.push.apple.com')) or p.username or p.password or p.port not in (None,443) or p.fragment or not p.path:
        raise ValueError('only Apple Web Push endpoints supported')
    keys=sub.get('keys',{})
    if not isinstance(keys,dict): raise ValueError('invalid subscription keys')
    dh,auth=keys.get('p256dh'),keys.get('auth')
    if not isinstance(dh,str) or not isinstance(auth,str) or len(dh)>100 or len(auth)>40 or len(unb64(dh))!=65 or unb64(dh)[0]!=4 or len(unb64(auth))!=16:
        raise ValueError('invalid subscription keys')
    return {'endpoint':endpoint,'keys':{'p256dh':dh,'auth':auth}}

class Service:
    def __init__(self,path):
        path=pathlib.Path(path);path.mkdir(mode=0o700,parents=True,exist_ok=True)
        self.state=State(path/'state.sqlite')
        key=path/'vapid.pem'
        if not key.exists():
            v=Vapid();v.generate_keys();v.save_key(str(key));os.chmod(key,0o600)
        self.key=str(key)
        self.public=b64(Vapid.from_file(self.key).public_key.public_bytes(Encoding.X962,PublicFormat.UncompressedPoint))
        self.pair_lock=threading.Lock();self.pair_attempts=[];self.test_last=0
    def allow_pair(self):
        now=time.monotonic()
        with self.pair_lock:
            self.pair_attempts=[t for t in self.pair_attempts if now-t<60]
            if len(self.pair_attempts)>=8:return False
            self.pair_attempts.append(now);return True
    def send(self,sub,payload,ttl=120):
        try:
            webpush(subscription_info=sub,data=json.dumps(payload,ensure_ascii=False),
                    vapid_private_key=self.key,vapid_claims={'sub':ORIGIN},
                    ttl=ttl,timeout=12,headers={'Urgency':'high','Topic':payload['tag'][:32]})
            return True
        except WebPushException as e:
            code=e.response.status_code if e.response is not None else None
            if code in (404,410): self.state.clear_if(sub)
            print('Push failed:',code,flush=True)
        except Exception as e:
            print('Push failed:',type(e).__name__,flush=True)
        return False
    def scan(self):
        with concurrent.futures.ThreadPoolExecutor(max_workers=4) as pool:
            next_scan=0
            while True:
                try:
                    if time.monotonic()>=next_scan:
                        next_scan=time.monotonic()+60
                        futures={pool.submit(status,entry['id']):entry for entry in self.state.snapshot()}
                        for future in concurrent.futures.as_completed(futures):
                            self.state.observe(futures[future],future.result())
                    for event in self.state.pending():
                        sub=self.state.subscription()
                        if not sub: break
                        room=event['room']; host,_=room_id(room)
                        payload={'title':event['title']+' 开播了','body':HOSTS[host]+' · 点按查看直播间','room':room,'tag':event['event']}
                        self.state.finish(event,self.send(sub,payload,ttl=600))
                except Exception as e: print('Scan failed:',type(e).__name__,flush=True)
                time.sleep(5)

def handler(service):
    class Handler(BaseHTTPRequestHandler):
        server_version='QiliuNotify'
        def log_message(self,*args): pass
        def output(self,code,obj=None,extra=None):
            data=json.dumps(obj or {},ensure_ascii=False).encode()
            self.send_response(code)
            self.send_header('Content-Type','application/json; charset=utf-8')
            self.send_header('Cache-Control','no-store')
            self.send_header('X-Content-Type-Options','nosniff')
            for k,v in (extra or {}).items():self.send_header(k,v)
            self.send_header('Content-Length',str(len(data)));self.end_headers();self.wfile.write(data)
        def fail(self,code,message):
            self.output(code,{'error':message})
        def role(self):
            auth=self.headers.get('Authorization','')
            if auth.startswith('Bearer '):return service.state.role(auth[7:])
            jar=http.cookies.SimpleCookie()
            try:jar.load(self.headers.get('Cookie',''))
            except http.cookies.CookieError:return None
            return service.state.role(jar['qiliu_notify'].value) if 'qiliu_notify' in jar else None
        def body(self):
            n=int(self.headers.get('Content-Length','0'))
            if n<1 or n>64000 or 'application/json' not in self.headers.get('Content-Type',''):raise ValueError('invalid request')
            data=json.loads(self.rfile.read(n))
            if not isinstance(data,dict):raise ValueError('invalid request')
            return data
        def do_GET(self):
            path=urllib.parse.urlsplit(self.path).path
            if path==PREFIX+'api/status':
                if not self.role():return self.fail(401,'尚未配对')
                return self.output(200,{**service.state.summary(),'publicKey':service.public})
            if path==PREFIX+'api/health':return self.output(200,{'status':'ok'})
            names={'':'index.html','index.html':'index.html','app.js':'app.js','app.css':'app.css','sw.js':'sw.js','manifest.webmanifest':'manifest.webmanifest','icon.png':'icon.png','icon-notify.png':'icon-notify.png'}
            name=names.get(path.removeprefix(PREFIX)) if path.startswith(PREFIX) else None
            if not name:return self.fail(404,'无此页面')
            data=(STATIC/name).read_bytes()
            kind='application/manifest+json' if name.endswith('.webmanifest') else mimetypes.guess_type(name)[0] or 'application/octet-stream'
            self.send_response(200);self.send_header('Content-Type',kind+('; charset=utf-8' if name.endswith(('.js','.css','.html','.webmanifest')) else ''))
            self.send_header('Cache-Control','no-store');self.send_header('X-Content-Type-Options','nosniff')
            self.send_header('Content-Security-Policy',"default-src 'self'; script-src 'self'; style-src 'self'; img-src 'self'; connect-src 'self'; worker-src 'self'; frame-ancestors 'none'; base-uri 'none'; form-action 'self'")
            self.send_header('Referrer-Policy','no-referrer')
            self.send_header('Content-Length',str(len(data)));self.end_headers();self.wfile.write(data)
        def do_POST(self):self.modify()
        def do_PUT(self):self.modify()
        def modify(self):
            path=urllib.parse.urlsplit(self.path).path
            origin=self.headers.get('Origin')
            # Native requests have no Origin and use a non-simple header too.
            if (origin is not None and origin!=ORIGIN) or self.headers.get('X-Qiliu-Client')!='1':
                return self.fail(403,'无法验证请求来源')
            try:
                body=self.body()
                if path==PREFIX+'api/pair' and self.command=='POST':
                    if not service.allow_pair():return self.fail(429,'请稍后重试')
                    role=body.get('role')
                    if role not in ('native','web'):return self.fail(400,'无效配对类型')
                    if role=='web' and origin!=ORIGIN:return self.fail(403,'无效来源')
                    token=service.state.pair(body.get('code'),role)
                    if not token:return self.fail(401,'配对码无效、已使用或过期')
                    if role=='native':return self.output(200,{'token':token})
                    return self.output(200,{'paired':True},{'Set-Cookie':f'qiliu_notify={token}; Path={PREFIX}; Secure; HttpOnly; SameSite=Strict; Max-Age=31536000'})
                role=self.role()
                if not role:return self.fail(401,'尚未配对')
                if path==PREFIX+'api/rooms' and self.command=='PUT' and role=='native':
                    return self.output(200,service.state.sync(body.get('enabled'),body.get('rooms')))
                if path==PREFIX+'api/native-link' and self.command=='POST' and role=='web':
                    return self.output(200,{'code':service.state.new_native_link()})
                if path==PREFIX+'api/push' and self.command=='POST' and role=='web':
                    service.state.set_subscription(validate_push(body.get('subscription')))
                    return self.output(200,service.state.summary())
                if path==PREFIX+'api/test' and self.command=='POST' and role=='web':
                    sub=service.state.subscription()
                    if not sub:return self.fail(409,'尚未启用通知')
                    with service.pair_lock:
                        now=time.monotonic()
                        if now-service.test_last<10:return self.fail(429,'请稍后重试')
                        service.test_last=now
                    if not service.send(sub,{'title':'栖流通知已连接','body':'这是一条来自通知服务器的测试通知。','tag':secrets.token_hex(12)}):
                        return self.fail(503,'推送服务暂不可用')
                    service.state.test_accepted()
                    return self.output(200,{'accepted':True})
                return self.fail(403,'无权执行该操作')
            except (ValueError,TypeError,KeyError):return self.fail(400,'请求数据无效')
            except Exception as e:
                print('Request failed:',type(e).__name__,flush=True);return self.fail(500,'服务器暂不可用')
    return Handler

def main():
    os.umask(0o077)
    p=argparse.ArgumentParser();p.add_argument('--state',required=True);p.add_argument('--port',type=int,default=18766);p.add_argument('--pair',action='store_true')
    args=p.parse_args()
    origin=urllib.parse.urlsplit(ORIGIN)
    if not args.pair and (not os.environ.get('QILIU_NOTIFY_ORIGIN') or origin.scheme!='https' or not origin.hostname or origin.path or origin.query or origin.fragment or origin.username or origin.password):
        p.error('set QILIU_NOTIFY_ORIGIN to the public HTTPS origin, without a path')
    service=Service(args.state)
    if args.pair:
        print(service.state.new_pair());return
    server=ThreadingHTTPServer(('127.0.0.1',args.port),handler(service))
    threading.Thread(target=service.scan,daemon=True).start()
    print('Qiliu Notify ready',flush=True);server.serve_forever()
if __name__=='__main__':main()
