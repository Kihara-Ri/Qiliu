'use strict';
const $=id=>document.getElementById(id);
const installed=matchMedia('(display-mode: standalone)').matches || navigator.standalone===true;
let session=null, registration=null;
const message=t=>$('message').textContent=t;
async function api(path,body){
  const options=body===undefined?{}:{method:'POST',headers:{'Content-Type':'application/json','X-Qiliu-Client':'1'},body:JSON.stringify(body)};
  const r=await fetch('api/'+path,{...options,credentials:'same-origin',cache:'no-store'});const d=await r.json();
  if(!r.ok){const e=new Error(d.error||'连接失败');e.status=r.status;throw e}return d;
}
function render(data){
  session=data;$('pair').hidden=true;$('ready').hidden=false;$('rooms').hidden=false;
  $('pushState').textContent=data.pushReady?'服务已连接':'待启用';$('pushState').classList.toggle('on',data.pushReady);
  $('syncState').textContent=data.lastSync?(data.enabled?'原生栖流订阅已同步':'原生栖流已关闭提醒'):(data.nativePaired?'原生栖流已配对，等待同步':'原生栖流尚未连接');
  $('nativeSetup').hidden=!!data.lastSync;
  if(data.lastSync)$('nativeLink').hidden=true;
  $('count').textContent=data.lastSync?data.rooms.length+' 位':'未同步';
  $('empty').textContent=data.lastSync?'请在栖流中点亮主播旁的小铃铛。':'连接原生栖流后，才会显示需要推送的主播。';
  $('empty').hidden=data.rooms.length>0;
  const list=$('watchList');list.replaceChildren();
  for(const room of data.rooms){const li=document.createElement('li'),label=document.createElement('span'),state=document.createElement('small');label.textContent=room.title;
    const fresh=room.last_ok&&Date.now()/1000-room.last_ok<180;
    state.textContent=fresh?(room.known===1?'直播中':'未开播'):'等待查询';state.classList.toggle('live',fresh&&room.known===1);li.append(label,state);list.append(li)}
  $('enable').disabled=!registration||!installed;
  $('enable').textContent=data.pushReady?'重新连接通知':'启用通知';$('test').hidden=!data.pushReady||!installed;
}
async function refresh(){
  try{render(await api('status'))}catch(e){if(e.status===401){$('pair').hidden=!installed;$('ready').hidden=true;$('rooms').hidden=true}else message(e.message)}
}
function bytes(v){v=v.replace(/-/g,'+').replace(/_/g,'/');return Uint8Array.from(atob(v+'='.repeat((4-v.length%4)%4)),c=>c.charCodeAt(0))}
$('install').hidden=installed;
$('pairForm').addEventListener('submit',async e=>{e.preventDefault();message('正在连接…');try{await api('pair',{role:'web',code:$('code').value.trim()});$('code').value='';message('配对成功');await refresh()}catch(e){message(e.message)}});
$('enable').addEventListener('click',async()=>{
  if(!session||!registration||!installed)return;
  $('enable').disabled=true;message('正在请求系统通知权限…');
  try{
    // A direct user gesture invokes the subscription API. Do not request on page load.
    const sub=await registration.pushManager.subscribe({userVisibleOnly:true,applicationServerKey:bytes(session.publicKey)});
    await api('push',{subscription:sub.toJSON()});message('已启用，可以发送测试通知。');await refresh();
  }catch(e){message('未启用：'+e.message+'。请确认系统设置中允许栖流通知。');$('enable').disabled=false}
});
$('connectNative').addEventListener('click',async()=>{
  const b=$('connectNative');b.disabled=true;
  try{const d=await api('native-link',{});$('nativeLink').href='qiliu://pair?code='+encodeURIComponent(d.code);$('nativeLink').hidden=false;message('点击「打开栖流并同步主播」。连接链接五分钟内有效。')}
  catch(e){message(e.message)}finally{b.disabled=false}
});
$('test').addEventListener('click',async()=>{const b=$('test');b.disabled=true;try{await api('test',{});message('苹果推送服务已接受测试请求，请检查通知中心。')}catch(e){message(e.message)}finally{b.disabled=false}});
const room=new URLSearchParams(location.search).get('room');
if(room&&/^https:\/\/(?:www\.huya\.com|live\.bilibili\.com|www\.douyu\.com|live\.douyin\.com|v\.douyin\.com|www\.twitch\.tv)\/[A-Za-z0-9_-]+\/?$/.test(room)){$('room').hidden=false;$('openRoom').href='qiliu://live?room='+encodeURIComponent(room)}
(async()=>{
  if('serviceWorker'in navigator && 'PushManager'in window && installed){
    try{await navigator.serviceWorker.register('sw.js',{scope:'/qiliu-notify/'});registration=await navigator.serviceWorker.ready}catch(e){message('无法连接通知组件：'+e.message)}
  }
  await refresh();document.addEventListener('visibilitychange',()=>{if(!document.hidden)refresh()});window.addEventListener('pageshow',refresh);setInterval(()=>{if(!document.hidden)refresh()},30000);
})();
