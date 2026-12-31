'use strict';
const test=require('node:test'),assert=require('node:assert/strict'),fs=require('node:fs/promises'),path=require('node:path'),os=require('node:os');
const {createStore,scope}=require('../src/store.cjs');
const {createReplica,recordChanges,mergeReplicas,materialize,validateReplica}=require('../src/sync.cjs');
const aid='00000000-0000-4000-8000-000000000001',bid='00000000-0000-4000-8000-000000000002';
const empty=()=>({habits:[],logs:{}}),first='2026-12-30',second='2026-12-31';
const habit=(id='read',extra={})=>({id,name:'Чтение',icon:'book',color:'sage',schedule:[0,1,2,3,4,5,6],target:3,unit:'мин',note:'',startDate:first,archivedAt:null,...extra});
const up=h=>({kind:'upsertHabit',habit:h}),mark=(habitId,date,value)=>({kind:'setLog',habitId,date,value});
const get=async store=>JSON.parse((await store.handle({path:'/api/state',method:'GET'})).body);
const post=(store,ops,extra={})=>store.handle({path:'/api/ops',method:'POST',body:JSON.stringify({accountScope:scope,ops,...extra})});
async function fixture(t){const dir=await fs.mkdtemp(path.join(os.tmpdir(),'ritm-win-test-'));t.after(()=>fs.rm(dir,{recursive:true,force:true}));return dir;}
function view(s){return {habits:s.habits,logs:s.logs};}
test('private first launch, validate local op and durable restart; different data directories independent',async t=>{
 const d=await fixture(t),a=createStore({dataRoot:path.join(d,'a')}),b=createStore({dataRoot:path.join(d,'b')});
 let s=await get(a);assert.equal(s.version,0);assert.equal(s.accountScope,scope);
 let r=await post(a,[up(habit()),mark('read',first,2)]);assert.equal(r.status,200);s=JSON.parse(r.body);assert.equal(s.version,1);assert.equal(s.logs.read[first],2);
 assert.deepEqual(await get(createStore({dataRoot:path.join(d,'a')})),s);
 assert.deepEqual(view(await get(b)),empty());
 assert.equal(JSON.parse((await post(a,[mark('read',first,2)])).body).version,1); // idempotency
 r=await post(a,[mark('read',first,0)]);assert.equal(r.status,200);assert.deepEqual(JSON.parse(r.body).logs,{});
});
test('atomic malformed batch, scope check, stale replacement, duplicate and reserved IDs, bounded dates',async t=>{
 const d=await fixture(t),a=createStore({dataRoot:d});
 for(const ops of [[up(habit()),mark('read','2026-02-31',1)],[up(habit()),mark('read',first,-1)],[up(habit('constructor'))],[up(habit('x',{schedule:[1,1]}))],[mark('missing',first,1)]])assert.equal((await post(a,ops)).status,400);
 assert.equal((await get(a)).version,0);
 assert.equal((await post(a,[up(habit())],{accountScope:'other'})).status,409);
 assert.equal((await post(a,[up(habit())])).status,200);
 let r=await post(a,[{kind:'replaceState',state:empty()}],{baseVersion:0});assert.equal(r.status,409);
 r=await post(a,[{kind:'replaceState',state:empty()}],{baseVersion:1});assert.equal(r.status,200);
 assert.deepEqual(view(await get(a)),empty());
});
test('rapid mutations serialize, absolute counters from independent dates retained',async t=>{
 const d=await fixture(t),a=createStore({dataRoot:d});assert.equal((await post(a,[up(habit())])).status,200);
 const dates=['2026-12-29',first,second];const responses=await Promise.all(dates.map((d,i)=>post(a,[mark('read',d,i+1)])));assert.ok(responses.every(r=>r.status===200));
 const saved=await get(a);assert.equal(saved.version,4);assert.deepEqual(saved.logs.read,Object.fromEntries(dates.map((d,i)=>[d,i+1])));
});
test('Apple-compatible replica format, independently edited records and tombstones converge',()=>{
 let a=recordChanges(createReplica(aid),empty(),{habits:[habit('a')],logs:{a:{[first]:1}}});
 let b=recordChanges(createReplica(bid),empty(),{habits:[habit('b',{name:'Сербский'})],logs:{b:{[second]:2}}});
 const beforeA=structuredClone(a),beforeB=structuredClone(b);
 a=mergeReplicas(a,b);b=mergeReplicas(b,beforeA);let expected=materialize(a);
 assert.deepEqual(expected,materialize(b));assert.equal(expected.logs.a[first],1);assert.equal(expected.logs.b[second],2);
 const nextA=structuredClone(expected),nextB=structuredClone(expected);nextA.logs.a[first]=3;nextB.logs.a[second]=2;
 a=recordChanges(a,expected,nextA);b=recordChanges(b,expected,nextB);
 const oldA=a,oldB=b;a=mergeReplicas(a,b);b=mergeReplicas(b,oldA);
 assert.deepEqual(materialize(a),materialize(b));assert.equal(materialize(a).logs.a[first],3);assert.equal(materialize(a).logs.a[second],2);
 expected=materialize(a);let cleared=structuredClone(expected);delete cleared.logs.a[first];a=recordChanges(a,expected,cleared);b=mergeReplicas(b,a);b=mergeReplicas(b,oldA);assert.equal(materialize(b).logs.a[first],undefined);assert.equal(b.marks.a[first].value,0);
 const removed={habits:cleared.habits.filter(h=>h.id!=='a'),logs:{b:cleared.logs.b}};
 a=recordChanges(a,cleared,removed);b=mergeReplicas(b,a);b=mergeReplicas(b,beforeA);b=mergeReplicas(b,beforeB);
 assert.deepEqual(materialize(b),removed);assert.ok(!Object.hasOwn(b.habits.a,'habit'));assert.deepEqual(b.habits.a.deleted,b.habits.a.stamp);
 // Codable expects these exact fields and nil optionals omitted.
 assert.deepEqual(validateReplica(JSON.parse(JSON.stringify(b))),b);
});
test('deterministic same record conflict, detect cloned actor divergent data',()=>{
 const base=recordChanges(createReplica(aid),empty(),{habits:[habit()],logs:{read:{[first]:1}}});
 const remote=mergeReplicas(createReplica(bid),base),old=materialize(base);
 const x=recordChanges(base,old,{habits:old.habits,logs:{read:{[first]:2}}});
 const y=recordChanges(remote,old,{habits:old.habits,logs:{read:{[first]:3}}});
 assert.deepEqual(materialize(mergeReplicas(x,y)),materialize(mergeReplicas(y,x)));
 const clone=recordChanges(base,old,{habits:old.habits,logs:{read:{[first]:4}}});
 assert.throws(()=>mergeReplicas(x,clone),/конфликтующие/);
});
test('real folder cycle with two devices and literal Swift Codable fixture; offline merge, local version, stable own IDs',async t=>{
 const d=await fixture(t),folder=path.join(d,'icloud');await fs.mkdir(folder);
 const rootA=path.join(d,'journal-A'),rootB=path.join(d,'journal-B');
 let a=createStore({dataRoot:rootA}),b=createStore({dataRoot:rootB});
 // Literal Apple schema emitted by CloudReplica (optional deleted omitted).
 const swiftActor='00000000-0000-4000-8000-000000000003',stamp={counter:1,actor:swiftActor},swift={deviceID:swiftActor,schemaVersion:1,clock:1,habits:{read:{habit:habit('read'),stamp,birth:stamp,ordinal:0}},marks:{read:{[first]:{value:2,stamp}}}};
 const cloud=path.join(folder,'Ritm-Sync-v1');await fs.mkdir(cloud);await fs.writeFile(path.join(cloud,`device-${swiftActor}.json`),JSON.stringify(swift));
 assert.equal((await post(a,[up(habit('a')),mark('a',second,1)])).status,200);assert.equal((await post(b,[up(habit('b')),mark('b',first,3)])).status,200);
 let r=await a.syncFolder(folder);assert.equal(r.status,'synced');assert.equal(r.peerSeen,true);assert.equal(r.changed,true);
 r=await b.syncFolder(folder);assert.equal(r.status,'synced');assert.equal(r.peerSeen,true);
 assert.equal((await a.syncFolder(folder)).status,'synced');
 assert.deepEqual(view(await get(a)),view(await get(b)));const s=await get(a);assert.equal(s.habits.length,3);assert.equal(s.logs.read[first],2);
 const oldFiles=(await fs.readdir(cloud)).sort();assert.equal(oldFiles.length,3);
 a=createStore({dataRoot:rootA});assert.equal((await a.syncFolder(folder)).status,'synced');assert.deepEqual((await fs.readdir(cloud)).sort(),oldFiles);
 const exactSwift=JSON.parse(await fs.readFile(path.join(cloud,`device-${swiftActor}.json`),'utf8'));assert.deepEqual(exactSwift,swift); // never overwrite a peer
 assert.equal((await post(a,[mark('read',second,1)])).status,200);assert.equal((await post(b,[mark('read',first,0)])).status,200);
 await a.syncFolder(folder);await b.syncFolder(folder);await a.syncFolder(folder);
 assert.deepEqual(view(await get(a)),view(await get(b)));assert.equal((await get(a)).logs.read[first],undefined);assert.equal((await get(a)).logs.read[second],1);
});
test('placeholder and corrupt peer defer/stop merge without erasing local journal; damaged own journal not replaced',async t=>{
 const d=await fixture(t),folder=path.join(d,'icloud');await fs.mkdir(folder);const root=path.join(d,'private'),a=createStore({dataRoot:root});
 await post(a,[up(habit()),mark('read',first,1)]);const before=await get(a);const cloud=path.join(folder,'Ritm-Sync-v1');await fs.mkdir(cloud);
 const f=path.join(cloud,`device-${aid}.json`),placeholder=path.join(cloud,`.device-${aid}.json.icloud`);
 await fs.writeFile(placeholder,'');let r=await a.syncFolder(folder);assert.equal(r.status,'pending');assert.deepEqual(await get(a),before);assert.equal((await fs.readdir(cloud)).length,1);
 await fs.unlink(placeholder);await fs.writeFile(f,'not-json');r=await a.syncFolder(folder);assert.equal(r.status,'error');assert.deepEqual(await get(a),before);assert.equal(await fs.readFile(f,'utf8'),'not-json');
 await fs.unlink(f);r=await a.syncFolder(folder);assert.equal(r.status,'synced');
 const journal=path.join(root,'journal-v1.json');await fs.writeFile(journal,'corrupt');
 const restarted=createStore({dataRoot:root});assert.equal((await restarted.handle({path:'/api/state',method:'GET'})).status,503);
 assert.equal((await post(restarted,[up(habit())])).status,503);assert.equal(await fs.readFile(journal,'utf8'),'corrupt');
});
test('cloud directory unavailable; journal remains available and local edits succeed',async t=>{
 const d=await fixture(t),a=createStore({dataRoot:path.join(d,'local')});await post(a,[up(habit())]);
 const r=await a.syncFolder(path.join(d,'missing'));assert.equal(r.status,'pending');
 assert.equal((await post(a,[mark('read',second,2)])).status,200);assert.equal((await get(a)).logs.read[second],2);
});

test('slow provider hydration does not block local saves; sync merges changes made during I/O',async t=>{
 const d=await fixture(t),folder=path.join(d,'icloud'),cloud=path.join(folder,'Ritm-Sync-v1');await fs.mkdir(cloud,{recursive:true});const root=path.join(d,'local'),a=createStore({dataRoot:root});
 await post(a,[up(habit('local'))]);
 const peer=recordChanges(createReplica(aid),empty(),{habits:[habit('peer')],logs:{peer:{[first]:3}}});
 const peerPath=path.join(cloud,`device-${aid}.json`);await fs.writeFile(peerPath,JSON.stringify(peer));
 const originalOpen=fs.open;let release,entered;
 const enteredPromise=new Promise(r=>entered=r),gate=new Promise(r=>release=r);
 fs.open=async function(file,...args){if(file===peerPath){entered();await gate;}return originalOpen.call(this,file,...args)};
 try{
  const syncing=a.syncFolder(folder);await enteredPromise;
  const result=await Promise.race([post(a,[mark('local',second,2)]),new Promise((_,reject)=>{const timer=setTimeout(()=>reject(Error('local journal blocked by provider')),1500);timer.unref()})]);
  assert.equal(result.status,200);release();
  const synced=await syncing;assert.equal(synced.status,'synced');assert.equal(synced.changed,true);
  const state=await get(a);assert.equal(state.logs.local[second],2);assert.equal(state.logs.peer[first],3);
 }finally{release();fs.open=originalOpen;}
});
