'use strict';
const fs=require('node:fs/promises'),path=require('node:path');
const {StoreError,check,isObject,contents,applyOperations,isDeepStrictEqual:equal,BODY_LIMIT}=require('./validation.cjs');
const {createReplica,recordChanges,mergeReplicas,materialize,validateReplica,loadFolder,saveOwn,atomicWrite,Pending,BYTE_LIMIT}=require('./sync.cjs');
const scope='ritm-native-private-v1', emptyContents=()=>({habits:[],logs:{}});
const reply=(status,data)=>({status,body:JSON.stringify(data)});
const stateContents=s=>({habits:s.habits,logs:s.logs});
function createStore({dataRoot}={}){
 if(typeof dataRoot!=='string'||!path.isAbsolute(dataRoot))throw Error('Expected explicit absolute private dataRoot');
 const file=path.join(dataRoot,'journal-v1.json'),installation=createReplica().deviceID;let state,readFailure,queue=Promise.resolve(),syncBusy=false;
 const exclusive=fn=>{const current=queue.then(fn);queue=current.catch(()=>{});return current};
 async function load(){
  if(readFailure)throw readFailure;
  if(state)return state;
  try{
   const metadata=await fs.lstat(file);
   if(!metadata.isFile()||metadata.isSymbolicLink()||metadata.size>BYTE_LIMIT+1_000_000)throw Error('not a safe journal');
   const data=await fs.readFile(file);
   if(data.length>BYTE_LIMIT+1_000_000)throw Error('too large');
   const raw=JSON.parse(data.toString('utf8'));check(isObject(raw)&&Number.isSafeInteger(raw.version)&&raw.version>=0,'Повреждён файл дневника.',503);
   const clean=contents(raw),replica=raw.replica==null?undefined:validateReplica(raw.replica);
   if(replica)check(equal(materialize(replica),clean),'Повреждены сведения о синхронизации.',503);
   state={version:raw.version,...clean,...(replica?{replica}:{})};
  }catch(error){
   if(error.code==='ENOENT'){state={version:0,...emptyContents()};return state;}
   readFailure=new StoreError(503,'Не удалось прочитать локальный дневник. Файл оставлен без изменений.');throw readFailure;
  }
  return state;
 }
 const currentReplica=()=>state.replica??recordChanges(createReplica(installation),emptyContents(),stateContents(state));
 const wire=()=>reply(200,{version:state.version,...stateContents(state),accountScope:scope});
 async function persist(next){await fs.mkdir(dataRoot,{recursive:true,mode:0o700});await atomicWrite(file,JSON.stringify(next));state=next;}
 async function handle({path:route,method,body}={}){
  return exclusive(async()=>{
   try{
    await load();
    if(route==='/api/state'&&method==='GET')return wire();
    if(route!=='/api/ops'||method!=='POST')return reply(405,{error:'Запрос не поддерживается.'});
    check(typeof body==='string','Некорректное изменение.');
    check(Buffer.byteLength(body)<=BODY_LIMIT,'Слишком большой объём данных.',413);
    let req;try{req=JSON.parse(body);}catch{return reply(400,{error:'Не удалось прочитать изменения.'});}
    check(isObject(req),'Некорректное изменение.');
    if(req.accountScope!=null&&req.accountScope!==scope)return reply(409,{code:'ACCOUNT_CHANGED',error:'Изменения относятся к другому дневнику.'});
    check(req.baseVersion==null||(Number.isSafeInteger(req.baseVersion)&&req.baseVersion>=0),'Некорректная версия дневника.');
    const prior=stateContents(state),next=applyOperations(prior,req.ops);
    if(equal(prior,next))return wire();
    if(req.ops.some(op=>op.kind==='replaceState')&&req.baseVersion!=null&&req.baseVersion!==state.version)return reply(409,{error:'Дневник уже изменился. Повтори импорт после проверки.'});
    check(state.version<Number.MAX_SAFE_INTEGER,'Переполнена версия дневника.',503);
    const replica=recordChanges(currentReplica(),prior,next);
    await persist({version:state.version+1,...materialize(replica),replica});return wire();
   }catch(error){return reply(error.status??503,{error:error.status?error.message:'Не удалось сохранить данные на устройстве.',...(error.code&&error.status?{code:error.code}:{})});}
  });
 }
 async function syncFolder(directory){
  let changed=false,peerSeen=false;
  const packet=(status,error)=>({ok:status==='synced',pending:status==='pending',status,changed,version:state?.version??0,peerSeen,...(status==='synced'?{lastSync:new Date().toISOString()}:{}),...(error?{error}:{})});
  if(syncBusy)return packet('pending');syncBusy=true;
  try{
   const deviceID=await exclusive(async()=>{await load();return currentReplica().deviceID;});
   // Provider downloads/writes are outside the local journal operation queue.
   const batch=await loadFolder(directory,deviceID);peerSeen=batch.replicas.some(p=>p.deviceID!==deviceID);
   if(batch.pending)return packet('pending');
   const exportState=await exclusive(async()=>{
    await load();let replica=currentReplica();
    for(const remote of batch.replicas)replica=mergeReplicas(replica,remote);
    const merged=materialize(replica),same=equal(merged,stateContents(state));
    const beforeVersion=state.version;check(same||beforeVersion<Number.MAX_SAFE_INTEGER,'Переполнена версия дневника.',503);
    const next={version:beforeVersion+(same?0:1),...merged,replica};
    if(!equal(next,state)){await persist(next);changed=next.version!==beforeVersion;}
    return {replica,version:state.version};
   });
   await saveOwn(exportState.replica,batch);
   const edited=await exclusive(()=>state.version!==exportState.version);
   return packet(edited?'pending':'synced');
  }catch(error){
   if(error instanceof Pending)return packet('pending');
   return packet('error',error.status?error.message:'Не удалось прочитать или обновить папку. Локальные данные сохранены.');
  }finally{syncBusy=false;}
 }
 return {handle,syncFolder,scope};
}
module.exports={createStore,scope};
