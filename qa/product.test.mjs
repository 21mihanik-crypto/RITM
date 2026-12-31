import test from 'node:test';
import assert from 'node:assert/strict';
import vm from 'node:vm';
import {readFile} from 'node:fs/promises';
import api,{applyOperations} from '../worker/index.js';
const here=new URL('../',import.meta.url); const file=p=>readFile(new URL(p,here));
const logic=vm.runInNewContext((await file('web/logic.js')).toString()+'\nRitm', {Date,structuredClone,Intl});
const attrs={name:'Движение',icon:'walk',color:'sage',schedule:[1,3,5],target:3,unit:'км',note:'',startDate:'2026-03-23',archivedAt:null};
const habit=(id='a',extra={})=>({...attrs,id,...extra});
const state=(h,mark={})=>({version:0,habits:[h],logs:{[h.id]:mark}});
const body=r=>r.json();
const clean=x=>JSON.parse(JSON.stringify(x));
function memoryDB(){
 const rows=new Map(); const tick=()=>new Promise(r=>setImmediate(r)); const stats={conflicts:0};
 return {stats,prepare(sql){return {bind(...p){return {
 async first(){await tick();const x=rows.get(p[0]);return x?structuredClone(x):null;},
 async run(){await tick();if(sql.startsWith('INSERT')){const [id,v,payload]=p;if(rows.has(id)){stats.conflicts++;return {meta:{changes:0}}}rows.set(id,{version:v,payload});return {meta:{changes:1}}}
 if(sql.startsWith('UPDATE')){const [v,payload,id,previous]=p,x=rows.get(id);if(!x||x.version!==previous){stats.conflicts++;return {meta:{changes:0}}}rows.set(id,{version:v,payload});return {meta:{changes:1}}}throw Error(sql)}
 }}}}};
}
function request(db,path,uid,ops,extra={}){const headers={};if(uid)headers['oai-authenticated-user-id']=uid;if(ops){headers.origin='https://ritm.example';headers['content-type']='application/json'}return api.fetch(new Request('https://ritm.example/api/'+path,{method:ops?'POST':'GET',headers,body:ops?JSON.stringify({ops,...extra}):undefined}),{DB:db})}
const up=h=>({kind:'upsertHabit',habit:h});const set=(id,date,value)=>({kind:'setLog',habitId:id,date,value});

test('local civil day and Monday-of-week stay correct across year, leap day and DST',()=>{
 assert.equal(logic.shift('2024-03-01',-1),'2024-02-29');assert.equal(logic.week('2027-01-03'),'2026-12-28');assert.equal(logic.day(new Date(2026,11,31,23,59)),'2026-12-31');
 for(const start of ['2026-03-28','2026-10-24','2026-03-07','2026-10-31']){let d=start;for(let i=0;i<4;i++){const next=logic.shift(d,1);assert.ok(next>d);assert.equal(logic.shift(next,-1),d);d=next;}}
});
test('schedule excludes days before creation, non-scheduled days, and archive day onward',()=>{
 const h=habit('a',{archivedAt:'2026-03-30'});
 for(const d of ['2026-03-20','2026-03-24','2026-03-29','2026-03-30','2026-04-01'])assert.equal(logic.due(h,d),false,d);
 for(const d of ['2026-03-23','2026-03-25','2026-03-27'])assert.equal(logic.due(h,d),true,d);
});
test('a weekend is neutral; unfinished today does not break streak; yesterday does',()=>{
 const h=habit();const s=state(h,{'2026-03-23':3,'2026-03-25':3,'2026-03-27':3});
 assert.equal(logic.streak(s,h,'2026-03-29'),3);assert.equal(logic.streak(s,h,'2026-03-30'),3);assert.equal(logic.streak(s,h,'2026-03-31'),0);
 s.logs.a['2026-03-30']=2;assert.equal(logic.streak(s,h,'2026-03-31'),0);
 s.logs.a['2026-03-30']=3;assert.equal(logic.streak(s,h,'2026-03-31'),4);
});
test('progress numerator counts only fulfilled scheduled targets, not a partial count',()=>{
 const a=habit(),b=habit('b',{target:1}),c=habit('c',{schedule:[2]});const s={version:4,habits:[a,b,c],logs:{a:{'2026-03-23':2},b:{'2026-03-23':1},c:{'2026-03-23':1}}};
 let p=logic.score(s,'2026-03-23');assert.equal(p.done,1);assert.equal(p.total,2);assert.equal(p.pct,50);
 s.logs.a['2026-03-23']=3;assert.equal(logic.score(s,'2026-03-23').pct,100);assert.equal(logic.score(s,'2026-03-22').total,0);
});
test('offline absolute ops converge with server, retries and undo do not add twice',()=>{
 const s={version:0,habits:[],logs:{}},h=habit();const ops=[up(h),set('a','2026-03-23',1),set('a','2026-03-23',2),set('a','2026-03-23',3)];
 const local=logic.apply(s,ops),server=applyOperations(s,ops);assert.deepEqual(clean(local),server);assert.deepEqual(applyOperations(server,ops),server);assert.equal(s.habits.length,0);
 const cleared=logic.apply(local,[set('a','2026-03-23',0)]);assert.equal(logic.value(cleared,h,'2026-03-23'),0);assert.equal(logic.value(local,h,'2026-03-23'),3);
});
test('private API requires login; separate authenticated accounts have separate states',async()=>{
 const db=memoryDB();let r=await request(db,'state',null);assert.equal(r.status,401);assert.match(r.headers.get('cache-control'),/no-store/);
 assert.equal((await request(db,'ops','alice',[up(habit())])).status,200);
 r=await request(db,'state','bob');assert.equal((await body(r)).habits.length,0);assert.match(r.headers.get('cache-control'),/no-store/);
 assert.equal((await body(await request(db,'state','alice'))).habits.length,1);
});
test('two devices, concurrent inserts and later marks on different days: no lost writes',async()=>{
 const db=memoryDB();let results=await Promise.all(['a','b'].map(id=>request(db,'ops','one',[up(habit(id))])));assert.ok(results.every(r=>r.ok));
 results=await Promise.all(['2026-03-23','2026-03-25','2026-03-27'].map((d,i)=>request(db,'ops','one',[set('a',d,i+1)])));assert.ok(results.every(r=>r.ok));
 const s=await body(await request(db,'state','one'));assert.equal(s.habits.length,2);assert.deepEqual(s.logs.a,{'2026-03-23':1,'2026-03-25':2,'2026-03-27':3});assert.ok(db.stats.conflicts>0);
 const replay=await body(await request(db,'ops','one',[set('a','2026-03-27',3)]));assert.equal(replay.version,s.version);
});
test('JSON round trip retains records; stale destructive restore returns conflict; invalid import is atomic',async()=>{
 const db=memoryDB(),uid='one',h=habit(),old=await body(await request(db,'ops',uid,[up(h),set('a','2026-03-23',1)]));
 const backup=JSON.parse(JSON.stringify(old));const {accountScope,...record}=old;assert.deepEqual(applyOperations(record,[{kind:'replaceState',state:backup}]),record);
 const after=await body(await request(db,'ops',uid,[set('a','2026-03-25',2)]));
 const stale=await request(db,'ops',uid,[{kind:'replaceState',state:backup}],{baseVersion:old.version});assert.equal(stale.status,409);
 const invalid=await request(db,'ops',uid,[up(habit('b')),{kind:'replaceState',state:{habits:[h],logs:{a:{'2026-02-31':1}}}}],{baseVersion:after.version});assert.equal(invalid.status,400);
 assert.deepEqual(await body(await request(db,'state',uid)),after);
});
test('iOS launch configuration, touch icon, standalone manifest and icon dimensions',async()=>{
 const ui=(await file('web/index.html')).toString(),m=JSON.parse(await file('web/manifest.webmanifest'));
 assert.match(ui,/apple-touch-icon/);assert.match(ui,/apple-mobile-web-app-capable/);assert.equal(m.display,'standalone');assert.equal(m.scope,'/');assert.equal(m.start_url,'/');
 for(const size of [192,512]){const icon=m.icons.find(i=>i.sizes===`${size}x${size}`);assert.ok(icon);const image=await file('web/'+icon.src.replace(/^\//,''));assert.equal(image.subarray(1,4).toString(),'PNG');assert.equal(image.readUInt32BE(16),size);assert.equal(image.readUInt32BE(20),size);}
});

test('buffered edits belonging to the previous signed-in account are not uploaded to a different account',async()=>{
 const db=memoryDB(),a=await body(await request(db,'state','alice')),b=await body(await request(db,'state','bob'));
 assert.ok(a.accountScope&&b.accountScope&&a.accountScope!==b.accountScope);const replay=await request(db,'ops','bob',[up(habit())],{accountScope:a.accountScope});assert.equal(replay.status,409);
 assert.deepEqual((await body(await request(db,'state','bob'))).habits,[]);
});
