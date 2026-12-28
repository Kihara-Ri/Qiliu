"""Status-only adapters. Never download or resolve media streams."""
import json
import re
import urllib.request
import urllib.parse

UA = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/141.0.0.0 Safari/537.36'
HOSTS = {'www.huya.com': '虎牙', 'live.bilibili.com': 'Bilibili', 'www.douyu.com': '斗鱼', 'live.douyin.com': '抖音', 'v.douyin.com': '抖音', 'www.twitch.tv': 'Twitch'}


def room_id(url):
    if not isinstance(url, str) or len(url) > 180:
        raise ValueError('invalid room')
    p = urllib.parse.urlsplit(url)
    if p.scheme != 'https' or p.netloc not in HOSTS or p.query or p.fragment:
        raise ValueError('invalid room')
    slug = p.path.strip('/')
    if not re.fullmatch(r'[A-Za-z0-9_-]{1,64}', slug):
        raise ValueError('invalid room')
    if p.netloc == 'live.bilibili.com' and not slug.isdigit():
        raise ValueError('invalid Bilibili room')
    if p.netloc == 'www.twitch.tv' and not re.fullmatch(r'[a-z0-9_]{1,25}', slug):
        raise ValueError('invalid Twitch channel')
    canonical = f'https://{p.netloc}/{slug}' + ('/' if p.netloc == 'v.douyin.com' else '')
    if url != canonical:
        raise ValueError('non-canonical room')
    return p.netloc, slug


class RestrictedRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        p=urllib.parse.urlsplit(newurl)
        if p.scheme!='https' or p.username or p.password or p.port not in (None,443): raise ValueError('unsafe redirect')
        host=p.hostname or ''
        if not any(host==domain or host.endswith('.'+domain) for domain in ('huya.com','bilibili.com','douyu.com','douyin.com','iesdouyin.com','amemv.com','twitch.tv')):
            raise ValueError('unexpected redirect')
        return super().redirect_request(req,fp,code,msg,headers,newurl)
OPENER=urllib.request.build_opener(RestrictedRedirect())

def fetch(url, headers=None, payload=None):
    req = urllib.request.Request(url, data=json.dumps(payload).encode() if payload is not None else None,
                                 headers={'User-Agent': UA, **(headers or {})})
    with OPENER.open(req, timeout=8) as r:
        data = r.read(4_000_000 + 1)
        if len(data) > 4_000_000: raise ValueError('oversized response')
        return data.decode('utf-8'), r.url


def status(url):
    """Explicit live/offline, otherwise None; network and parse failure are unknown."""
    host, rid = room_id(url)
    try:
        if host == 'www.huya.com':
            d = json.loads(fetch(f'https://mp.huya.com/cache.php?m=Live&do=profileRoom&roomid={rid}&showSecret=1', {'Referer':url})[0])
            return {'ON': True, 'OFF': False, 'REPLAY': False}.get(d['data']['liveStatus'].upper()) if str(d['status']) == '200' else None
        if host == 'live.bilibili.com':
            d = json.loads(fetch(f'https://api.live.bilibili.com/room/v1/Room/get_info?room_id={rid}', {'Referer':url})[0])
            return {'1': True, '0': False, '2': False}.get(str(d['data']['live_status'])) if str(d['code']) == '0' else None
        if host == 'www.douyu.com':
            if not rid.isdigit():
                html, _ = fetch('https://m.douyu.com/' + rid)
                raw = re.search(r'<script id="vike_pageContext" type="application/json">(.*?)</script>', html, re.S)
                rid = str(json.loads(raw.group(1))['pageProps']['room']['roomInfo']['roomInfo']['rid'])
                if not rid.isdigit(): return None
            d = json.loads(fetch('https://www.douyu.com/betard/' + rid)[0])['room']
            s, replay = str(d['show_status']), str(d.get('videoLoop'))
            return False if s in ('0','2') or (s == '1' and replay == '1') else True if s == '1' and replay == '0' else None
        if host in ('live.douyin.com','v.douyin.com'):
            html, final = fetch(url, {'Referer':'https://live.douyin.com/'})
            h = urllib.parse.urlsplit(final).hostname or ''
            if not (h.endswith('.douyin.com') or h.endswith('.iesdouyin.com') or h == 'webcast.amemv.com'): return None
            for chunk in html.split('push('):
                if 'roomStore' not in chunk: continue
                try:
                    arr = json.loads(chunk.split(')</script>',1)[0]); raw = arr[-1]
                    obj = json.JSONDecoder().raw_decode(raw.split('"roomStore":',1)[1].lstrip())[0]
                    return {'2': True, '4': False}.get(str(obj['roomInfo']['room']['status']))
                except (ValueError, TypeError, IndexError, KeyError): continue
            return None
        if host == 'www.twitch.tv':
            headers = {'Client-ID':'kimne78kx3ncx6brgo4mv6wki5h1ko','Origin':'https://player.twitch.tv','Referer':'https://player.twitch.tv/','Content-Type':'application/json'}
            payload = {'operationName':'ChannelShell','variables':{'login':rid},'extensions':{'persistedQuery':{'version':1,'sha256Hash':'fea4573a7bf2644f5b3f2cbbdcbee0d17312e48d2e55f080589d053aad353f11'}}}
            d = json.loads(fetch('https://gql.twitch.tv/gql', headers, payload)[0])['data']['userOrError']
            if not d['login'] or 'stream' not in d: return None
            return False if d['stream'] is None else True if isinstance(d['stream'],dict) and d['stream'] else None
    except Exception:
        return None
    return None
