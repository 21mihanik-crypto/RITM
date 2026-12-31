import test from 'node:test';
import assert from 'node:assert/strict';
import vm from 'node:vm';
import {readFile} from 'node:fs/promises';
const SRC=await readFile(new URL('../web/sw.js',import.meta.url),'utf8');
const origin='https://ritm.example';
const assets=['/','/index.html','/logic.js','/app.js','/icon-192.png','/manifest.webmanifest'];
function boot(){
 const listeners=new Map(),cached=new Map(),data={fetches:[],reads:0,offline:false,redirectOn:null};
 const key=x=>typeof x==='string'?new URL(x,origin).pathname:new URL(x.url).pathname;
 const store={async put(k,r){cached.set(key(k),r)},async match(k){data.reads++;return cached.get(key(k))}};
 const ctx={self:{location:{origin},addEventListener:(k,v)=>listeners.set(k,v),skipWaiting:async()=>{},clients:{claim:async()=>{}}},Request:class {constructor(path,opts){this.url=new URL(path,origin).href;Object.assign(this,opts)}},URL,Response,Set,Error,caches:{open:async()=>store,keys:async()=>['unrelated-cache','ritm-shell-previous'],delete:async k=>{data.deleted??=[];data.deleted.push(k)}},fetch:async req=>{const pathname=key(req);data.fetches.push(pathname);if(data.offline)throw Error('offline');const redirected=data.redirectOn===pathname;return {ok:true,redirected,url:redirected?'https://login.example/':origin+pathname,headers:{get:n=>n==='x-ritm-asset'?'shell':null},text:async()=>pathname}}};
 vm.runInNewContext(SRC.replaceAll('__BUILD_ID__','product-test').replace('__STATIC_URLS__',JSON.stringify(assets)),ctx);
 function dispatch(name,request){let promise;listeners.get(name)({request,waitUntil:p=>{promise=p},respondWith:p=>{promise=p}});return promise;}
 return {data,cached,dispatch};
}
const req=(url,mode='cors',method='GET')=>({method,mode,url:new URL(url,origin).href});
test('offline shell: installing precaches the known static asset list and opens Home with no network',async()=>{
 const {data,dispatch,cached}=boot(); await dispatch('install');assert.deepEqual([...cached.keys()],assets);await dispatch('activate');assert.deepEqual(data.deleted,['ritm-shell-previous']);
 data.offline=true;const home=await dispatch('fetch',req('/','navigate'));assert.equal(await home.text(),'/');const js=await dispatch('fetch',req('/app.js'));assert.equal(await js.text(),'/app.js');
});
test('API, login responses and unknown locations are never served from the shell cache',async()=>{
 const {data,dispatch,cached}=boot();data.redirectOn='/';await assert.rejects(dispatch('install'));assert.equal(cached.size,0);
 for(const [path,mode,method] of [['/api/state'],['/api/ops','cors','POST'],['/signin','navigate'],['/?state=auth','navigate'],['https://other.example/app.js']])assert.equal(dispatch('fetch',req(path,mode,method)),undefined);
});
