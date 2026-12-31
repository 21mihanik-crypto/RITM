import {readFile} from 'node:fs/promises';import vm from 'node:vm';import {webcrypto} from 'node:crypto';import test from 'node:test';import assert from 'node:assert/strict';
import {applyOperations} from '../worker/index.js';
const src=await Promise.all(['logic','app'].map(k=>readFile(new URL('../web/'+k+'.js',import.meta.url),'utf8')));
const pause=()=>new Promise(r=>setImmediate(r));
function mockStorage(){const x=new Map();return {get length(){return x.size},key:n=>[...x.keys()][n],getItem:k=>x.get(k)??null,setItem:(k,v)=>x.set(k,String(v)),removeItem:k=>x.delete(k)};}
function service(){const rows=new Map(),result={user:'alice',calls:[],online:true};result.fetch=async (url,opts={})=>{await pause();if(!result.online)throw new TypeError('offline');const sc=result.user==='alice'?'a'.repeat(64):'b'.repeat(64),s=rows.get(result.user)||{version:0,habits:[],logs:{}};result.calls.push({url,opts,user:result.user});if(!result.user)return Response.json({error:'Войди в аккаунт'},{status:401});if(url==='/api/state')return Response.json({...s,accountScope:sc});if(url==='/api/ops'){const p=JSON.parse(opts.body);if(p.accountScope&&p.accountScope!==sc)return Response.json({code:'ACCOUNT_CHANGED',error:'Сменился аккаунт'},{status:409});if(p.ops.some(o=>o.kind==='replaceState')&&p.baseVersion!==undefined&&p.baseVersion!==s.version)return Response.json({error:'Новая версия'},{status:409});const updated={...applyOperations(s,p.ops),version:s.version+1};rows.set(result.user,updated);return Response.json({...updated,accountScope:sc});}throw Error('unhandled '+url)};result.rows=rows;return result;}
function mount(svc,storage=mockStorage()){
 const nodes=new Map(),winEvents={},docEvents={},downloads=[];const win={scrollTo(){},addEventListener:(k,f)=>winEvents[k]=f};let currentBlob;
 function element(id){if(nodes.has(id))return nodes.get(id);const n={innerHTML:'',dataset:{},style:{},addEventListener(){},setAttribute(){},showModal(){this.open=true},close(){this.open=false},click(){if(this.download)downloads.push({download:this.download,blob:currentBlob})}};nodes.set(id,n);return n;}
 const doc={documentElement:{dataset:{}},querySelector:element,querySelectorAll:()=>[],createElement:()=>element('_anchor'),addEventListener:(k,f)=>docEvents[k]=f,hidden:false};
 const timers=new Set();let errors=[];const c=vm.createContext({console,structuredClone,Intl,Blob,TextEncoder,Date,Promise,Math,Error,URL:Object.assign(class extends URL {},{createObjectURL:blob=>(currentBlob=blob,'blob:preview'),revokeObjectURL(){}}),AbortController,localStorage:storage,navigator:{get onLine(){return svc.online}},window:win,document:doc,location:{hash:'',origin:'https://ritm.example'},history:{replaceState(){}},fetch:svc.fetch,crypto:webcrypto,setTimeout(f,n,...args){if(n<50){const timer=setTimeout(()=>{try{f(...args)}catch(e){errors.push(e)}},n);timers.add(timer);return timer}return -1},clearTimeout, setInterval(){}});
 for(const txt of src)vm.runInContext(txt,c);const run=str=>vm.runInContext(str,c);
 return {storage,eval:run,body:()=>element('#app').innerHTML,winEvents,docEvents,downloads,click(a,extra={}){const b={dataset:{a,...extra},disabled:false};return docEvents.click({target:{closest:()=>b}})},async settle(){for(let i=0;i<12;i++){await pause();await new Promise(r=>setTimeout(r,1));}if(errors.length)throw errors[0]},dispose(){for(const timer of timers)clearTimeout(timer)}};
}
test('actual client: template is a deliberate choice; counter +/−/undo and offline reload work; two clients converge',async()=>{
 const svc=service(),store=mockStorage(),c=mount(svc,store);await c.settle();assert.match(c.body(),/Твоя первая привычка/);assert.equal(c.eval('state.habits.length'),0);
 c.click('template',{i:'1'});await c.settle();const id=c.eval('state.habits[0].id');assert.equal(svc.rows.get('alice')?.habits[0].name,'Прогулка');
 c.eval(`act([{kind:'upsertHabit',habit:{...state.habits[0],target:3,unit:'км'}}])`);await c.settle();svc.online=false;c.winEvents.offline?.();c.click('log',{id});c.click('log',{id});c.click('dec',{id});c.click('undo');assert.equal(c.eval('R.value(state,state.habits[0],today())'),2);c.dispose();
 const resumed=mount(svc,store);await resumed.settle();assert.equal(resumed.eval('R.value(state,state.habits[0],today())'),2);svc.online=true;resumed.winEvents.online?.();await resumed.settle();
 const other=mount(svc);await other.settle();assert.equal(other.eval('R.value(state,state.habits[0],today())'),2);other.click('export');const file=other.downloads[0];assert.match(file.download,/^ritm-.*\.json$/);const data=JSON.parse(await file.blob.text());assert.equal(data.habits.length,1);assert.equal(other.eval('validState('+JSON.stringify(data)+')'),true);other.dispose();resumed.dispose();
});
test('actual client: a pending offline edit is kept apart if the authenticated account changes',async()=>{
 const svc=service(),store=mockStorage(),alice=mount(svc,store);await alice.settle();alice.click('template',{i:'0'});await alice.settle();svc.online=false;alice.winEvents.offline?.();alice.click('template',{i:'1'});alice.dispose();svc.user='bob';svc.online=true;const bob=mount(svc,store);await bob.settle();assert.equal(bob.eval('state.habits.length'),0);assert.equal(svc.rows.get('bob')?.habits.length||0,0);bob.dispose();svc.user='alice';const again=mount(svc,store);await again.settle();assert.equal(again.eval('state.habits.length'),2);again.dispose();
});

test('after an explicit sign-out, an offline reload must not reopen the logged-out diary',async()=>{
 const svc=service(),storage=mockStorage(),c=mount(svc,storage);await c.settle();c.click('template',{i:'1'});await c.settle();svc.user=null;c.winEvents.focus();await c.settle();assert.doesNotMatch(c.body(),/Настроить: Прогулка/);c.dispose();svc.online=false;const offline=mount(svc,storage);await offline.settle();assert.doesNotMatch(offline.body(),/Настроить: Прогулка/);offline.dispose();
});
test('restoring an exported copy actually replaces data and never overwrites an intervening remote edit',async()=>{
 const svc=service(),c=mount(svc);await c.settle();c.click('template',{i:'1'});await c.settle();c.click('export');const file=c.downloads[0].blob;c.click('template',{i:'0'});await c.settle();await c.eval('fileIn')(file);c.click('restore');await c.settle();assert.equal(svc.rows.get('alice').habits.length,1);
 await c.eval('fileIn')(file);const other=mount(svc);await other.settle();other.click('template',{i:'2'});await other.settle();c.click('restore');await c.settle();assert.equal(svc.rows.get('alice').habits.length,2);assert.equal(c.eval('state.habits.length'),2);other.dispose();c.dispose();
});

test('switching away from an open habit editor closes the previous account’s private dialog',async()=>{
 const svc=service(),c=mount(svc);await c.settle();c.click('template',{i:'1'});await c.settle();c.click('edit',{id:c.eval('state.habits[0].id')});assert.ok(c.eval('dlg.open'));svc.user='bob';c.winEvents.focus();await c.settle();assert.equal(c.eval('!!dlg.open'),false);assert.equal(c.eval('form'),null);c.dispose();
});
test('import rejected locally when the backup cannot fit the server',async()=>{
 const svc=service(),c=mount(svc);await c.settle();c.click('template',{i:'1'});await c.settle();const h=JSON.parse(JSON.stringify(c.eval('state.habits[0]')));
 for(const data of [{habits:Array.from({length:241},(_,i)=>({...h,id:'test'+i})),logs:{}},{habits:[{...h,id:'a'.repeat(97)}],logs:{}},{habits:[{...h,archivedAt:'1970-01-01'}],logs:{}}])assert.equal(c.eval('validState('+JSON.stringify(data)+')'),false);c.dispose();
});

test('offline queued edits followed by a confirmed restore do not cause a false conflict with this same device',async()=>{
 const svc=service(),c=mount(svc);await c.settle();c.click('template',{i:'1'});await c.settle();c.click('export');const file=c.downloads[0].blob;
 svc.online=false;c.winEvents.offline?.();c.click('template',{i:'2'});await c.eval('fileIn')(file);c.click('restore');assert.equal(c.eval('state.habits.length'),1);svc.online=true;c.winEvents.online?.();await c.settle();assert.equal(svc.rows.get('alice').habits.length,1);assert.equal(c.eval('state.habits.length'),1);c.dispose();
});

test('history does not accept pre-creation/future entries; archiving an already completed habit retains today’s history',async()=>{
 const svc=service(),c=mount(svc);await c.settle();c.click('template',{i:'1'});await c.settle();const id=c.eval('state.habits[0].id');
 for(const n of [-1,1]){c.eval(`date=R.shift(today(),${n})`);c.click('log',{id});assert.equal(c.eval('Object.keys(state.logs[state.habits[0].id]||{}).length'),0);}
 c.eval('date=today()');c.click('log',{id});await c.settle();c.click('archive',{id});c.click('confirmArchive',{id});await c.settle();assert.equal(c.eval('R.score(state,today()).done'),1);assert.equal(c.eval('R.due(state.habits[0],R.shift(today(),1))'),false);c.dispose();
});
