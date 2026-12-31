import {test} from 'node:test';
import assert from 'node:assert/strict';
import {createRequire} from 'node:module';
import {readFile,mkdtemp,mkdir,writeFile,readdir,rm} from 'node:fs/promises';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
const require=createRequire(import.meta.url);
const {createReplica,recordChanges,mergeReplicas,materialize}=require('../windows/src/sync.cjs');
const {createStore}=require('../windows/src/store.cjs');
const fixture=JSON.parse(await readFile(new URL('./fixtures/apple-replica-v1.json',import.meta.url),'utf8'));
const empty={habits:[],logs:{}},winID='10000000-0000-4000-8000-000000000002',day1='2026-12-30',day2='2026-12-31';
const appleHabit=fixture.habits['apple-walk'].habit;
const mkHabit=(id='windows-read')=>({...appleHabit,id,name:'Чтение (Windows)',icon:'book',color:'amber',target:1,unit:'',note:''});
const clone=x=>structuredClone(x);
function ui(x){return {habits:x.habits,logs:x.logs}}
function get(store){return store.handle({path:'/api/state',method:'GET',body:null})}
function post(store,ops,extras={}){return store.handle({path:'/api/ops',method:'POST',body:JSON.stringify({accountScope:'ritm-native-private-v1',ops,...extras})})}
function packet(p){assert.equal(p.status,200,JSON.stringify(p));return typeof p.body==='string'?JSON.parse(p.body):p.body}
const up=h=>({kind:'upsertHabit',habit:h}),mark=(habitId,date,value)=>({kind:'setLog',habitId,date,value});

test('Swift Codable fixture: omitted optional deleted/habit fields decode, deleted habit and zero marks stay hidden',()=>{
 const state=materialize(clone(fixture));assert.deepEqual(state.habits,[appleHabit]);assert.deepEqual(state.logs,{'apple-walk':{[day1]:2}});
 let nullOptionals=clone(fixture);nullOptionals.habits['apple-walk'].deleted=null;nullOptionals.habits['apple-deleted'].habit=null;
 assert.deepEqual(materialize(nullOptionals),state);
});
test('merge Apple and Windows replicas created independently, preserving both; absolute marks and zero tombstone survive delayed Apple file',()=>{
 const wh=mkHabit();const w=recordChanges(createReplica(winID),empty,{habits:[wh],logs:{[wh.id]:{[day2]:1}}});
 const aw=mergeReplicas(clone(fixture),clone(w)),wa=mergeReplicas(clone(w),clone(fixture));
 assert.deepEqual(materialize(aw),materialize(wa));const before=materialize(wa);assert.deepEqual(new Set(before.habits.map(h=>h.id)),new Set([appleHabit.id,wh.id]));
 const next=clone(before);delete next.logs['apple-walk'][day1];next.logs['apple-walk'][day2]=3;
 let edited=recordChanges(wa,before,next);edited=JSON.parse(JSON.stringify(edited));const after=materialize(mergeReplicas(edited,clone(fixture)));
 assert.equal(after.logs['apple-walk'][day1]??0,0);assert.equal(after.logs['apple-walk'][day2],3);assert.equal(after.logs[wh.id][day2],1);
 // Swift CloudReplica schema uses these fields, not per-device file clocks or JS-only side channels.
 const mark=edited.marks['apple-walk'][day1];assert.equal(mark.value,0);assert.equal(typeof mark.stamp.counter,'number');assert.match(mark.stamp.actor,/^[0-9a-f-]{36}$/);assert.equal(edited.schemaVersion,1);
});
test('cross-platform concurrent same-day changes converge independently of merge order; cloned actor collision is rejected',()=>{
 const a=mergeReplicas(createReplica('10000000-0000-4000-8000-000000000003'),clone(fixture));const b=mergeReplicas(createReplica(winID),clone(fixture));
 const before=materialize(a),one=clone(before),two=clone(before);one.logs['apple-walk'][day1]=1;two.logs['apple-walk'][day1]=3;
 const a2=recordChanges(a,before,one),b2=recordChanges(b,before,two);const left=materialize(mergeReplicas(clone(a2),clone(b2))),right=materialize(mergeReplicas(clone(b2),clone(a2)));
 assert.deepEqual(left,right);assert.ok([1,3].includes(left.logs['apple-walk'][day1]));
 const c1=recordChanges(clone(a),before,one),c2=recordChanges(clone(a),before,two);assert.throws(()=>mergeReplicas(c1,c2));
});
test('Windows store accepts Apple file schema, persists native backup-compatible journal, recovers offline edits and rejects corrupt peer',async()=>{
 const root=await mkdtemp(join(tmpdir(),'ritm-win-interop-'));try {
   const folder=join(root,'iCloud Drive','Ritm');const child=join(folder,'Ritm-Sync-v1');await mkdir(child,{recursive:true});
   const appleName=`device-${fixture.deviceID}.json`;await writeFile(join(child,appleName),JSON.stringify(fixture));
   const journalDir=join(root,'win-data');let store=await createStore({dataRoot:journalDir});
   const wh=mkHabit();assert.equal((await post(store,[up(wh),mark(wh.id,day2,1)])).status,200);
   const result=await store.syncFolder(folder);assert.ok(result.ok,JSON.stringify(result));let read=packet(await get(store));assert.equal(read.habits.length,2);assert.equal(read.logs['apple-walk'][day1],2);assert.equal(read.logs[wh.id][day2],1);
   // File written by Windows must be Swift decodable, carry deviceID and integer logical clock.
   const own=(await readdir(child)).find(n=>n.startsWith('device-')&&n.endsWith('.json')&&n!==appleName);assert.ok(own);
   const exported=JSON.parse(await readFile(join(child,own),'utf8'));assert.equal(exported.schemaVersion,1);assert.match(exported.deviceID,/^[0-9a-f-]{36}$/);assert.deepEqual(materialize(exported),ui(read));
   // Saving a native-compatible JSON backup and relaunching never needs a cloud connection.
   store=await createStore({dataRoot:journalDir});assert.deepEqual(ui(packet(await get(store))),ui(read));
   const badDir=join(root,'not-folder');await writeFile(badDir,'offline');const failed=await store.syncFolder(badDir);assert.equal(failed.ok,false);
   assert.equal((await post(store,[mark('apple-walk',day1,0)])).status,200);assert.equal(packet(await get(store)).logs['apple-walk']?.[day1]??0,0);
   const recovered=await store.syncFolder(folder);assert.ok(recovered.ok,JSON.stringify(recovered));assert.equal(packet(await get(store)).logs['apple-walk']?.[day1]??0,0);
   await writeFile(join(child,'device-10000000-0000-4000-8000-000000000009.json'),'broken');const before=ui(packet(await get(store)));const corrupt=await store.syncFolder(folder);assert.equal(corrupt.ok,false);assert.deepEqual(ui(packet(await get(store))),before);
 } finally {await rm(root,{recursive:true,force:true})}
});
