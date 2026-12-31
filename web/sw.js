/* Static application shell only. Auth redirects, credentials, history and API data are never cached. */
const CACHE='ritm-shell-__BUILD_ID__';
const ASSETS=__STATIC_URLS__, allowed=new Set(ASSETS);
const isShell=(r,p)=>r.ok && !r.redirected && r.headers.get('x-ritm-asset')==='shell' && new URL(r.url).origin===self.location.origin && new URL(r.url).pathname===p;
self.addEventListener('install',event=>event.waitUntil((async()=>{
 const cache=await caches.open(CACHE);
 for(const path of ASSETS){const req=new Request(path,{cache:'reload',credentials:'same-origin'}),response=await fetch(req);if(!isShell(response,path))throw Error('Нет оболочки приложения');await cache.put(path,response)}
 await self.skipWaiting();
})()));
self.addEventListener('activate',event=>event.waitUntil((async()=>{for(const name of await caches.keys())if(name.startsWith('ritm-shell-')&&name!==CACHE)await caches.delete(name);await self.clients.claim()})()));
self.addEventListener('fetch',event=>{
 const r=event.request,u=new URL(r.url);if(r.method!=='GET'||u.origin!==self.location.origin||!allowed.has(u.pathname)||u.search)return;
 if(r.mode==='navigate'){
   event.respondWith((async()=>{try{return await fetch(r)}catch{const c=await caches.open(CACHE);return await c.match(u.pathname)||Response.error()}})());
 }else{event.respondWith((async()=>{const c=await caches.open(CACHE),hit=await c.match(u.pathname);return hit||fetch(r)})())}
});
