import base64, json, tempfile, threading, unittest
from http.server import ThreadingHTTPServer
from urllib.request import Request,urlopen
from urllib.error import HTTPError
from notify import Service,handler,validate_push,PREFIX,ORIGIN,b64
from py_vapid import Vapid
from unittest.mock import patch
class HTTPTests(unittest.TestCase):
    def setUp(self):
        self.tmp=tempfile.TemporaryDirectory();self.s=Service(self.tmp.name)
        self.code=self.s.state.new_pair()
        self.http=ThreadingHTTPServer(('127.0.0.1',0),handler(self.s))
        self.t=threading.Thread(target=self.http.serve_forever,daemon=True);self.t.start()
        self.url=f'http://127.0.0.1:{self.http.server_port}'+PREFIX+'api/'
    def tearDown(self):
        self.http.shutdown();self.http.server_close();self.tmp.cleanup()
    def req(self,path,body=None,token=None,cookie=None,method=None,origin=None,header=True):
        h={}
        if body is not None:h={'Content-Type':'application/json',**({'X-Qiliu-Client':'1'} if header else {})}
        if token:h['Authorization']='Bearer '+token
        if cookie:h['Cookie']=cookie
        if origin:h['Origin']=origin
        try:r=urlopen(Request(self.url+path,data=json.dumps(body).encode() if body is not None else None,headers=h,method=method),timeout=5)
        except HTTPError as e:r=e
        with r:return r.status,json.loads(r.read()),r.headers
    def test_vapid_claims_are_valid(self):
        result=Vapid.from_file(self.s.key).sign({'aud':'https://web.push.apple.com','sub':ORIGIN})
        self.assertTrue(result.get('Authorization','').startswith('vapid '))
    def test_full_flow_and_privacy(self):
        self.assertEqual(self.req('status')[0],401)
        self.assertEqual(self.req('pair',{'code':self.code,'role':'web'},origin='https://evil.example')[0],403)
        self.assertEqual(self.req('pair',{'code':self.code,'role':'native'},header=False)[0],403)
        code,body,_=self.req('pair',{'code':self.code,'role':'native'});self.assertEqual(code,200)
        native=body['token']
        room={'id':'https://live.bilibili.com/600560','title':'example'}
        self.assertEqual(self.req('rooms',{'enabled':True,'rooms':[room]},token=native,method='PUT')[0],200)
        code,_,h=self.req('pair',{'code':self.code,'role':'web'},origin=ORIGIN);self.assertEqual(code,200)
        cookie=h['Set-Cookie'].split(';')[0]
        self.assertIn('HttpOnly',h['Set-Cookie']);self.assertIn('Secure',h['Set-Cookie'])
        self.assertEqual(self.req('native-link',{},token=native)[0],403)
        self.assertEqual(self.req('native-link',{},cookie=cookie,origin=ORIGIN)[0],200)
        self.assertEqual(self.req('rooms',{'enabled':False,'rooms':[]},cookie=cookie,method='PUT',origin=ORIGIN)[0],403)
        wrong={'endpoint':'https://127.0.0.1/test','keys':{}}
        self.assertEqual(self.req('push',{'subscription':wrong},cookie=cookie,origin=ORIGIN)[0],400)
        sub={'endpoint':'https://web.push.apple.com/probe','keys':{'p256dh':b64(b'\x04'+b'a'*64),'auth':b64(b'b'*16)}}
        self.assertEqual(self.req('push',{'subscription':sub},cookie=cookie,origin=ORIGIN)[0],200)
        _,body,_=self.req('status',token=native)
        self.assertTrue(body['pushReady']);self.assertEqual(len(body['rooms']),1)
        with patch.object(self.s,'send',return_value=True) as send:
            self.assertEqual(self.req('test',{},cookie=cookie,origin=ORIGIN)[0],200)
            self.assertEqual(send.call_count,1)
            self.assertGreater(self.s.state.summary()["lastTestAccepted"],0)
        self.assertEqual(self.req('pair',{'code':self.code,'role':'web'},origin=ORIGIN)[0],401)
if __name__=='__main__':unittest.main()
