'use strict';
// Codable interoperability with native/Shared/CloudSyncStore.swift (schemaVersion 1).
// LWW registers per habit and day; tombstones, Lamport clock, idempotent replay.
const fs=require('node:fs/promises'),path=require('node:path'),crypto=require('node:crypto');
const {StoreError,check,isObject,validID,validDate,qty,byteLength,habit,contents,isDeepStrictEqual:equal}=require('./validation.cjs');
const BYTE_LIMIT=18_000_000,TOTAL_LIMIT=48_000_000,MAX_PEERS=24,MAX_RECORDS=3000,MAX_MARKS=135_000;
const validDevice=v=>typeof v==='string'&&/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/.test(v);
const stampCmp=(a,b)=>a.counter!==b.counter?Math.sign(a.counter-b.counter):a.actor<b.actor?-1:a.actor>b.actor?1:0;
const cmpText=(a,b)=>a<b?-1:a>b?1:0;
const fail=msg=>new StoreError(503,msg);
const ensure=(ok,msg)=>{if(!ok)throw fail(msg)};
class Pending extends Error {constructor(){super('Ожидаем данные папки.');this.pending=true}}
const createReplica=(deviceID=crypto.randomUUID())=>{ensure(validDevice(deviceID),'Некорректный идентификатор устройства.');return {schemaVersion:1,deviceID,clock:0,habits:{},marks:{}}};
function validateReplica(raw){
 ensure(isObject(raw)&&raw.schemaVersion===1&&validDevice(raw.deviceID)&&Number.isSafeInteger(raw.clock)&&raw.clock>=0&&raw.clock<Number.MAX_SAFE_INTEGER-1&&isObject(raw.habits)&&isObject(raw.marks),'Неизвестный формат файла синхронизации.');
 ensure(Object.keys(raw.habits).length<=MAX_RECORDS&&Object.keys(raw.marks).length<=MAX_RECORDS,'Слишком много записей в файле синхронизации.');
 const result=createReplica(raw.deviceID);result.clock=raw.clock;let count=0;
 const stamp=s=>{ensure(isObject(s)&&Number.isSafeInteger(s.counter)&&s.counter>0&&s.counter<=raw.clock&&validDevice(s.actor),'Повреждён счётчик синхронизации.');return {counter:s.counter,actor:s.actor};};
 for(const [id,r] of Object.entries(raw.habits)){
  ensure(validID(id)&&isObject(r),'Повреждена запись привычки.');
  const st=stamp(r.stamp),birth=stamp(r.birth),deleted=r.deleted==null?null:stamp(r.deleted);
  ensure(stampCmp(birth,st)<=0&&Number.isInteger(r.ordinal)&&r.ordinal>=0&&r.ordinal<=MAX_RECORDS&&(!deleted||stampCmp(deleted,st)<=0),'Повреждена запись привычки.');
  let h=null;
  if(r.habit!=null){h=habit(r.habit);ensure(h.id===id&&h.name===r.habit.name&&(!deleted||stampCmp(deleted,st)<0),'Повреждена привычка в папке синхронизации.')}
  else ensure(deleted&&stampCmp(deleted,st)===0,'Отсутствует отметка удаления.');
  result.habits[id]={...(h?{habit:h}:{}),stamp:st,birth,ordinal:r.ordinal,...(deleted?{deleted}:{})};
 }
 for(const [id,days] of Object.entries(raw.marks)){
  ensure(validID(id)&&Object.hasOwn(result.habits,id)&&isObject(days),'Повреждены отметки в папке синхронизации.');
  const entries={};
  for(const [date,r] of Object.entries(days)){ensure(++count<=MAX_MARKS&&validDate(date)&&isObject(r)&&qty(r.value),'Повреждены отметки в папке синхронизации.');entries[date]={value:r.value,stamp:stamp(r.stamp)};}
  result.marks[id]=entries;
 }
 ensure(byteLength(result)<=BYTE_LIMIT,'Дневник синхронизации переполнен.');
 return result;
}
function recordChanges(replica,before,after){
 before=contents(before);after=contents(after);
 const next=validateReplica(replica);if(equal(before,after))return next;
 ensure(next.clock<Number.MAX_SAFE_INTEGER-2,'Переполнен счётчик синхронизации.');
 const stamp={counter:++next.clock,actor:next.deviceID};
 const a=new Map(before.habits.map(h=>[h.id,h])),b=new Map(after.habits.map(h=>[h.id,h]));
 for(let i=0;i<after.habits.length;i++){const h=after.habits[i];if(equal(a.get(h.id),h))continue;const old=next.habits[h.id],living=!!old?.habit;next.habits[h.id]={habit:h,stamp,birth:living?old.birth:stamp,ordinal:living?old.ordinal:i,...(old?.deleted?{deleted:old.deleted}:{})};}
 for(const h of before.habits)if(!b.has(h.id)){const old=next.habits[h.id];next.habits[h.id]={stamp,birth:old?.birth??stamp,ordinal:old?.ordinal??0,deleted:stamp};}
 for(const id of new Set([...Object.keys(before.logs),...Object.keys(after.logs)])){
  const l=before.logs[id]??{},r=after.logs[id]??{};
  for(const d of new Set([...Object.keys(l),...Object.keys(r)]))if(l[d]!==r[d])(next.marks[id]??={})[d]={value:r[d]??0,stamp};
 }
 return validateReplica(next);
}
function materialize(replica){
 const ordered=Object.values(replica.habits).filter(r=>r.habit!=null).sort((a,b)=>stampCmp(a.birth,b.birth)||a.ordinal-b.ordinal||cmpText(a.habit.id,b.habit.id));
 const habits=ordered.map(r=>r.habit),logs={};
 for(const h of habits){const deleted=replica.habits[h.id].deleted;for(const [d,m] of Object.entries(replica.marks[h.id]??{}))if(m.value>0&&(!deleted||stampCmp(deleted,m.stamp)<0))(logs[h.id]??={})[d]=m.value;}
 return contents({habits,logs});
}
function mergeReplicas(local,remote){
 const next=validateReplica(local),other=validateReplica(remote);
 next.clock=Math.max(next.clock,other.clock);
 for(const [id,r] of Object.entries(other.habits)){
  let l=next.habits[id];if(!l){next.habits[id]=r;continue;}
  const cmp=stampCmp(l.stamp,r.stamp);
  ensure(cmp!==0||(equal(l.habit,r.habit)&&equal(l.birth,r.birth)&&l.ordinal===r.ordinal),'Обнаружены конфликтующие копии одного устройства.');
  const deleted=[l.deleted,r.deleted].filter(Boolean).sort(stampCmp).at(-1);
  if(cmp<0)l=r;
  next.habits[id]={...l,...(deleted?{deleted}:{})};
 }
 for(const [id,days] of Object.entries(other.marks))for(const [d,r] of Object.entries(days)){
  const l=next.marks[id]?.[d];
  if(l){const cmp=stampCmp(l.stamp,r.stamp);ensure(cmp!==0||l.value===r.value,'Обнаружены конфликтующие отметки одного устройства.');if(cmp>=0)continue;}
  (next.marks[id]??={})[d]=r;
 }
 const checked=validateReplica(next);materialize(checked);return checked;
}
// Writes completed to a sibling file and fsync'd before atomic rename. Never unlink destination as a fallback.
async function atomicWrite(file,data){
 const tmp=path.join(path.dirname(file),'.ritm-tmp-'+crypto.randomUUID());let fd;
 try{
  fd=await fs.open(tmp,'wx',0o600);await fd.writeFile(data,'utf8');await fd.sync();await fd.close();fd=null;
  let tries=0;
  for(;;){try{await fs.rename(tmp,file);break;}catch(error){if(!['EPERM','EACCES','EBUSY'].includes(error.code)||++tries>=4)throw error;await new Promise(r=>setTimeout(r,60*tries));}}
 }finally{if(fd)await fd.close().catch(()=>{});await fs.unlink(tmp).catch(()=>{});}
}
function actorFromName(name){return name.startsWith('device-')&&name.endsWith('.json')&&name.length>=48&&validDevice(name.slice(7,43))?name.slice(7,43):null;}
const ownName=id=>'device-'+id+'.json';
const transient=error=>error instanceof Pending||['ENOENT','EACCES','EPERM','EBUSY','EAGAIN','ETIMEDOUT','ENETDOWN','ENETUNREACH','EIO','UNKNOWN','ECANCELED','ENODATA'].includes(error?.code)||error?.name==='AbortError';
async function readSnapshot(file,actor,budget){
 try{
  // Do not follow links to unrelated records. Cloud Files provider placeholders may hydrate on open.
  const meta=await fs.lstat(file);ensure(meta.isFile()&&!meta.isSymbolicLink()&&meta.size<=BYTE_LIMIT,'Недопустимый размер или тип файла синхронизации.');
  if(budget){budget.total+=meta.size;ensure(budget.total<=TOTAL_LIMIT,'Слишком большой общий объём файлов синхронизации.');}
  const flags=require('node:fs').constants.O_RDONLY | (process.platform==='win32'?0:(require('node:fs').constants.O_NOFOLLOW||0));
  let fd;try{
   fd=await fs.open(file,flags);const s=await fd.stat();ensure(s.isFile()&&s.size<=BYTE_LIMIT,'Недопустимый размер файла синхронизации.');
   if(budget&&s.size>meta.size){budget.total+=s.size-meta.size;ensure(budget.total<=TOTAL_LIMIT,'Слишком большой общий объём файлов синхронизации.');}
   // Read only the prevalidated maximum, even if the provider file grows.
   const bytes=Buffer.alloc(Math.min(s.size+1,BYTE_LIMIT+1));let read=0;
   while(read<bytes.length){const {bytesRead}=await fd.read(bytes,read,bytes.length-read,null);if(!bytesRead)break;read+=bytesRead;}
   if(read!==s.size)throw new Pending();
   let raw;try{raw=JSON.parse(bytes.subarray(0,read).toString('utf8'));}catch{throw fail('Файл синхронизации повреждён. Локальные данные сохранены.');}
   const replica=validateReplica(raw);ensure(replica.deviceID===actor,'Файл относится к другой копии устройства.');return replica;
  }finally{if(fd)await fd.close().catch(()=>{});}
 }catch(error){if(transient(error))throw new Pending();throw error;}
}
async function loadFolder(directory,deviceID){
 ensure(typeof directory==='string'&&path.isAbsolute(directory),'Выбери личную папку синхронизации.');
 let stat;
 try{stat=await fs.stat(directory)}catch(error){if(transient(error))throw new Pending();throw error}
 ensure(stat.isDirectory(),'Выбери личную папку синхронизации.');
 const folder=path.join(directory,'Ritm-Sync-v1');
 try{await fs.mkdir(folder,{mode:0o700})}catch(error){if(error.code!=='EEXIST'){if(transient(error))throw new Pending();throw error}}
 const meta=await fs.lstat(folder);ensure(meta.isDirectory()&&!meta.isSymbolicLink(),'Неверная папка синхронизации.');
 const batch={folder,replicas:[],own:null,pending:false},budget={total:0};
 let names;try{names=(await fs.readdir(folder)).sort()}catch(error){if(transient(error))throw new Pending();throw error}
 for(const name of names){
  if(name.startsWith('.')&&name.endsWith('.icloud')){if(actorFromName(name.slice(1,-7)))batch.pending=true;continue;}
  const actor=actorFromName(name);if(!actor)continue;ensure(batch.replicas.length<MAX_PEERS,'В папке слишком много копий устройств.');
  try{const replica=await readSnapshot(path.join(folder,name),actor,budget);batch.replicas.push(replica);if(name===ownName(deviceID))batch.own=replica;}
  catch(error){if(error instanceof Pending)batch.pending=true;else throw error;}
 }
 return batch;
}
async function saveOwn(replica,batch){
 if(batch.pending||equal(replica,batch.own))return;
 const file=path.join(batch.folder,ownName(replica.deviceID));
 try{
  const stat=await fs.lstat(file).catch(error=>{if(error.code==='ENOENT')return null;throw error;});
  if(stat){const latest=await readSnapshot(file,replica.deviceID);if(!equal(latest,batch.own))throw new Pending();}
  else if(batch.own)throw new Pending();
  const data=JSON.stringify(replica);ensure(Buffer.byteLength(data)<=BYTE_LIMIT,'Файл синхронизации слишком большой.');
  await atomicWrite(file,data);
 }catch(error){if(transient(error))throw new Pending();throw error;}
}
module.exports={createReplica,recordChanges,mergeReplicas,materialize,validateReplica,loadFolder,saveOwn,atomicWrite,Pending,BYTE_LIMIT,validDevice};
