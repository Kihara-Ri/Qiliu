import hashlib
import hmac
import json
import secrets
import sqlite3
import time
from contextlib import contextmanager
from platforms import room_id

def digest(v): return hashlib.sha256(v.encode()).hexdigest()

class State:
    def __init__(self, path):
        self.path = path
        with self.db() as db:
            db.executescript("""
            CREATE TABLE IF NOT EXISTS config(key TEXT PRIMARY KEY,value TEXT NOT NULL);
            CREATE TABLE IF NOT EXISTS rooms(id TEXT PRIMARY KEY,title TEXT NOT NULL,generation TEXT NOT NULL,
              known INTEGER,checked INTEGER,last_ok INTEGER);
            CREATE TABLE IF NOT EXISTS outbox(event TEXT PRIMARY KEY,room TEXT NOT NULL,generation TEXT NOT NULL,
              title TEXT NOT NULL,created INTEGER NOT NULL,attempt INTEGER NOT NULL DEFAULT 0,next_try INTEGER NOT NULL);
            """)
    @contextmanager
    def db(self):
        db=sqlite3.connect(self.path, timeout=10)
        db.row_factory=sqlite3.Row
        try:
            with db: yield db
        finally: db.close()
    @staticmethod
    def get(db,key,default=None):
        row=db.execute('SELECT value FROM config WHERE key=?',(key,)).fetchone()
        return row[0] if row else default
    @staticmethod
    def set(db,key,value):
        db.execute('INSERT INTO config VALUES(?,?) ON CONFLICT(key) DO UPDATE SET value=excluded.value',(key,str(value)))
    def new_pair(self, now=None):
        now=int(time.time() if now is None else now)
        code=secrets.token_hex(8).upper()
        with self.db() as d:
            self.set(d,'pair_hash',digest(code));self.set(d,'pair_expiry',now+86400)
            for role in ('native','web'): self.set(d,'pair_used_'+role,'0')
        return code
    def new_native_link(self,now=None):
        now=int(time.time() if now is None else now)
        code=secrets.token_hex(16).upper()
        with self.db() as d:
            self.set(d,'native_link_hash',digest(code))
            self.set(d,'native_link_expiry',now+300)
        return code
    def pair(self, code,role,now=None):
        now=int(time.time() if now is None else now)
        if role not in ('native','web') or not isinstance(code,str): return None
        with self.db() as d:
            d.execute('BEGIN IMMEDIATE')
            expected=self.get(d,'pair_hash','')
            candidate=digest(code.strip().upper())
            normal=(bool(expected) and hmac.compare_digest(candidate,expected)
                    and int(self.get(d,'pair_expiry','0'))>=now and self.get(d,'pair_used_'+role)!='1')
            linked=(role=='native' and hmac.compare_digest(candidate,self.get(d,'native_link_hash',''))
                    and int(self.get(d,'native_link_expiry','0'))>=now)
            if not (normal or linked): return None
            token=secrets.token_urlsafe(32)
            self.set(d,'pair_used_'+role,'1');self.set(d,'token_'+role,digest(token))
            if role=='native':
                self.set(d,'native_link_hash','')
                self.set(d,'native_link_expiry','0')
            if role=='web':
                self.set(d,'subscription','')
                self.set(d,'last_test_accepted','0')
                d.execute('UPDATE rooms SET known=NULL,checked=NULL,last_ok=NULL,generation=?',(secrets.token_hex(12),))
                d.execute('DELETE FROM outbox')
            return token
    def role(self,token):
        if not isinstance(token,str) or not 30<=len(token)<=100: return None
        with self.db() as d:
            for role in ('native','web'):
                if hmac.compare_digest(digest(token),self.get(d,'token_'+role,'')): return role
        return None
    def sync(self,enabled,rooms):
        if type(enabled) is not bool or not isinstance(rooms,list) or len(rooms)>100: raise ValueError('invalid subscription list')
        desired={}
        for item in rooms:
            if not isinstance(item,dict): raise ValueError('invalid room')
            rid,title=item.get('id'),item.get('title')
            room_id(rid)
            if not isinstance(title,str) or not title.strip() or len(title)>160: raise ValueError('invalid title')
            desired[rid]=title
        with self.db() as d:
            d.execute('BEGIN IMMEDIATE')
            old={r['id']:r for r in d.execute('SELECT * FROM rooms')}
            was=self.get(d,'enabled','0')=='1'
            for rid in old.keys()-desired.keys():
                d.execute('DELETE FROM rooms WHERE id=?',(rid,))
                d.execute('DELETE FROM outbox WHERE room=?',(rid,))
            for rid,title in desired.items():
                if rid not in old:
                    d.execute('INSERT INTO rooms(id,title,generation) VALUES(?,?,?)',(rid,title,secrets.token_hex(12)))
                else:
                    d.execute('UPDATE rooms SET title=? WHERE id=?',(title,rid))
            if was!=enabled:
                d.execute('UPDATE rooms SET known=NULL,checked=NULL,last_ok=NULL,generation=?',(secrets.token_hex(12),))
                d.execute('DELETE FROM outbox')
            self.set(d,'enabled','1' if enabled else '0')
            self.set(d,'last_sync',int(time.time()))
        return self.summary()
    def subscription(self):
        with self.db() as d:
            raw=self.get(d,'subscription')
            return json.loads(raw) if raw else None
    def set_subscription(self,value):
        with self.db() as d:
            d.execute('BEGIN IMMEDIATE')
            old=self.get(d,'subscription','')
            new=json.dumps(value,sort_keys=True) if value else ''
            if new!=old:
                self.set(d,'subscription',new)
                self.set(d,'last_test_accepted','0')
                d.execute('UPDATE rooms SET known=NULL,checked=NULL,last_ok=NULL,generation=?',(secrets.token_hex(12),))
                d.execute('DELETE FROM outbox')
    def clear_if(self,sub):
        with self.db() as d:
            current=self.get(d,'subscription','')
            if current and json.loads(current)==sub:
                self.set(d,'subscription','');d.execute('DELETE FROM outbox')
    def summary(self):
        with self.db() as d:
            return {'enabled':self.get(d,'enabled','0')=='1','pushReady':bool(self.get(d,'subscription','')), 'nativePaired':bool(self.get(d,'token_native','')),
              'rooms':[dict(r) for r in d.execute('SELECT id,title,known,checked,last_ok FROM rooms ORDER BY title')],
              'lastSync':int(self.get(d,'last_sync','0')), 'lastTestAccepted':int(self.get(d,'last_test_accepted','0'))}
    def test_accepted(self):
        with self.db() as d: self.set(d,'last_test_accepted',int(time.time()))
    def snapshot(self):
        with self.db() as d:
            if self.get(d,'enabled','0')!='1' or not self.get(d,'subscription',''): return []
            return [dict(r) for r in d.execute('SELECT id,title,generation FROM rooms ORDER BY id')]
    def observe(self,entry,live,now=None):
        now=int(time.time() if now is None else now)
        with self.db() as d:
            d.execute('BEGIN IMMEDIATE')
            row=d.execute('SELECT * FROM rooms WHERE id=? AND generation=?',(entry['id'],entry['generation'])).fetchone()
            if not row or self.get(d,'enabled')!='1' or not self.get(d,'subscription',''): return
            if type(live) is not bool:
                d.execute('UPDATE rooms SET checked=? WHERE id=?',(now,entry['id']))
                return
            if row['known']==0 and live:
                d.execute('INSERT INTO outbox(event,room,generation,title,created,next_try) VALUES(?,?,?,?,?,?)',
                          (secrets.token_hex(16),row['id'],row['generation'],row['title'],now,now))
            d.execute('UPDATE rooms SET known=?,checked=?,last_ok=? WHERE id=?',(int(live),now,now,entry['id']))
            if not live: d.execute('DELETE FROM outbox WHERE room=?',(entry['id'],))
    def pending(self,now=None):
        now=int(time.time() if now is None else now)
        with self.db() as d:
            d.execute('DELETE FROM outbox WHERE created<?',(now-900,))
            return [dict(r) for r in d.execute('SELECT o.* FROM outbox o JOIN rooms r ON o.room=r.id AND o.generation=r.generation WHERE o.next_try<=? AND r.known=1 ORDER BY o.created',(now,))]
    def finish(self,event,success,now=None):
        now=int(time.time() if now is None else now)
        with self.db() as d:
            if success: d.execute('DELETE FROM outbox WHERE event=?',(event['event'],))
            else: d.execute('UPDATE outbox SET attempt=attempt+1,next_try=? WHERE event=?',(now+min(300,30*2**min(event['attempt'],4)),event['event']))
