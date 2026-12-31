import {test} from 'node:test';import assert from 'node:assert/strict';
import vm from 'node:vm';import {readFile} from 'node:fs/promises';
const origin='https://ritm.test',urls=['/','/index.html','/app.js','/icon-192.png'];
const source=(await readFile(new URL('../web/sw.js',import.meta.url),'utf8')).replace('__BUILD_ID__','test-candidate').replace('__STATIC_URLS__',JSON.stringify(urls));
function sandbox(){
 let offline=false,blocked=false,authRedirect=false,auth=false,skip=0,claimed=0;
 const listeners={},names=new Map(),fetches=[];
 const makeResponse=(p)=>({ok:true,redirected:authRedirect,url:origin+(authRedirect?'/signin-with-chatgpt':p),headers:new Headers(auth?{}:{'x-ritm-asset':'shell'}),content:auth?'auth':'static'});
 const caches={async open(name){if(!names.has(name))names.set(name,new Map());const map=names.get(name);return {put:(k,v)=>map.set(k,v),match:(k)=>map.get(k)}},keys:()=>[...names.keys()],delete:n=>names.delete(n)};
 const self={location:new URL(origin),addEventListener:(n,f)=>listeners[n]=f,skipWaiting:()=>{skip++},clients:{claim:()=>{claimed++}}};
 const fetch=async req=>{const p=new URL(req.url,origin).pathname;fetches.push(p);if(offline)throw Error('offline');if(blocked)return {ok:false,status:401,headers:new Headers(),url:origin+p};return makeResponse(p)};
 class BaseRequest extends Request{constructor(url,init){super(new URL(url,origin),init)}}
 vm.runInNewContext(source,{URL,Request:BaseRequest,Response,Set,Promise,Error,self,caches,fetch});
 return {names,fetches,get skip(){return skip},get claimed(){return claimed},setOffline:b=>offline=b,setBlocked:b=>blocked=b,setAuth:b=>auth=b,setRedirect:b=>authRedirect=b,
   life:async n=>{let p;listeners[n]({waitUntil:v=>p=v});await p;},
   req:(p,mode='cors',method='GET')=>{let result=null;listeners.fetch({request:{url:new URL(p,origin).href,mode,method},respondWith:p=>{result=p}});return result}
 };
}
test('install caches only build allowlist and activation removes only obsolete Ritm shell caches',async()=>{const s=sandbox();await s.life('install');assert.equal(s.skip,1);assert.deepEqual(s.fetches,urls);assert.deepEqual([...s.names.values()][0].size,4);s.names.set('ritm-shell-old',new Map());s.names.set('neighbor-app',new Map());await s.life('activate');assert.equal(s.claimed,1);assert.deepEqual([...s.names.keys()],['ritm-shell-test-candidate','neighbor-app'])});
test('controlled offline navigation and assets served from previously installed static shell',async()=>{const s=sandbox();await s.life('install');s.setOffline(true);assert.equal((await s.req('/','navigate')).content,'static');assert.equal((await s.req('/app.js')).content,'static');assert.equal((await s.req('/icon-192.png')).content,'static')});
test('API, POST, sign-in, unrelated origins, or unknown URL are never intercepted',async()=>{const s=sandbox();for(const [p,m,method] of [['/api/state'],['/api/ops','cors','POST'],['/signin-with-chatgpt','navigate'],['/callback?token=example','navigate'],['/?private','navigate'],['https://outside.test/app.js'],['/','cors','POST']])assert.equal(s.req(p,m,method),null)});
test('online 401 and sign-in pages are never replaced with offline data or persisted',async()=>{const s=sandbox();await s.life('install');s.setBlocked(true);assert.equal((await s.req('/','navigate')).status,401);s.setBlocked(false);s.setAuth(true);assert.equal((await s.req('/','navigate')).content,'auth');assert.equal([...s.names.values()][0].get('/').content,'static');for(const mode of ['setAuth','setRedirect','setBlocked']){const fresh=sandbox();fresh[mode](true);await assert.rejects(()=>fresh.life('install'));assert.equal([...fresh.names.values()][0].size,0);assert.equal(fresh.skip,0)}});
