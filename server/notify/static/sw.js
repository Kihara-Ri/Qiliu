self.addEventListener('push',event=>{
  let data={};try{data=event.data?.json()||{}}catch{}
  const options={body:String(data.body||'打开栖流查看'),tag:String(data.tag||'qiliu'),icon:'/qiliu-notify/icon-notify.png',data:{room:typeof data.room==='string'?data.room:null}};
  event.waitUntil(self.registration.showNotification(String(data.title||'栖流通知'),options));
});
self.addEventListener('notificationclick',event=>{
  event.notification.close();
  const u=new URL('/qiliu-notify/',self.location.origin);
  if(event.notification.data?.room)u.searchParams.set('room',event.notification.data.room);
  event.waitUntil(self.clients.matchAll({type:'window',includeUncontrolled:true}).then(async clients=>{
    for(const c of clients){if(c.url.startsWith(self.location.origin+'/qiliu-notify/')){await c.navigate(u.href);return c.focus()}}
    return self.clients.openWindow(u.href);
  }));
});
// This worker does not cache app assets; activate small notification updates immediately.
self.addEventListener('install',event=>event.waitUntil(self.skipWaiting()));
self.addEventListener('activate',event=>event.waitUntil(self.clients.claim()));
