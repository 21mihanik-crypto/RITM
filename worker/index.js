// Production module. Only the platform supplies visitor identity; preview identity is separate.
const emptyState = () => ({version:0,habits:[],logs:{}});
const BODY_LIMIT=850000, DATA_LIMIT=750000, MAX_HABITS=240, MAX_LOGS=55000;
const statusError = (status, message) => Object.assign(new Error(message),{status});
const check=(okay,message)=>{if(!okay)throw statusError(400,message)};
const obj=v=>v!==null && typeof v==='object' && !Array.isArray(v);
const id=v=>typeof v==='string' && /^[A-Za-z0-9_-]{1,96}$/.test(v) && !Object.hasOwn(Object.prototype,v) && v!=='prototype';
const date=v=>{if(typeof v!=='string'||!/^\d{4}-\d\d-\d\d$/.test(v)||v<'1970-01-01'||v>'2200-12-31')return false;let d=new Date(v+'T12:00:00Z');return Number.isFinite(+d)&&d.toISOString().slice(0,10)===v};
const str=(v,max,req=false)=>typeof v==='string'&&v.length<=max&&(!req||!!v.trim())&&!/[\u0000-\u0008\u000b\u000c\u000e-\u001f]/.test(v);
function habit(h){
 check(obj(h)&&id(h.id)&&str(h.name,120,true)&&str(h.icon,64,true)&&str(h.color,64,true),'Некорректные поля привычки.');
 check(Array.isArray(h.schedule)&&h.schedule.length>0&&h.schedule.length<=7&&h.schedule.every(n=>Number.isInteger(n)&&n>=0&&n<=6)&&new Set(h.schedule).size===h.schedule.length,'Выбери дни недели.');
 check(Number.isSafeInteger(h.target)&&h.target>0&&h.target<=1000000&&str(h.unit,60)&&str(h.note,1600),'Проверь цель, единицу и заметку.');
 check(date(h.startDate)&&(h.archivedAt===null||(date(h.archivedAt)&&h.archivedAt>=h.startDate)),'Проверь даты привычки.');
 return {id:h.id,name:h.name.trim(),icon:h.icon,color:h.color,schedule:[...h.schedule],target:h.target,unit:h.unit,note:h.note,startDate:h.startDate,archivedAt:h.archivedAt};
}
function qty(n){return Number.isSafeInteger(n)&&n>=0&&n<=1000000}
function imported(s,version){
 check(obj(s)&&Array.isArray(s.habits)&&s.habits.length<=MAX_HABITS&&obj(s.logs),'Некорректная резервная копия.');
 const habits=s.habits.map(habit), ids=new Set(habits.map(h=>h.id));check(ids.size===habits.length,'В копии повторяются привычки.');
 const logs={};let count=0;
 for(const [key,entries] of Object.entries(s.logs)){
   check(id(key)&&ids.has(key)&&obj(entries),'Отметки не относятся к привычке.');const entriesOut={};
   for(const [d,v] of Object.entries(entries)){check(++count<=MAX_LOGS&&date(d)&&qty(v),'Некорректные отметки.');if(v>0)entriesOut[d]=v;}
   if(Object.keys(entriesOut).length)logs[key]=entriesOut;
 }
 return {version,habits,logs};
}
export function applyOperations(initial,ops){
 check(Array.isArray(ops)&&ops.length>0&&ops.length<=250,'Некорректный список изменений.');
 let s=structuredClone(initial);
 for(const op of ops){
   check(obj(op),'Некорректное изменение.');
   if(op.kind==='upsertHabit'){let h=habit(op.habit),index=s.habits.findIndex(x=>x.id===h.id);if(index===-1){check(s.habits.length<MAX_HABITS,'Достигнут предел привычек.');s.habits.push(h)}else{s.habits[index]=h}}
   else if(op.kind==='setLog'){let k=op.habitId;check(id(k)&&s.habits.some(h=>h.id===k)&&date(op.date)&&qty(op.value),'Некорректная отметка.');if(op.value){(s.logs[k]||={})[op.date]=op.value}else if(s.logs[k]){delete s.logs[k][op.date];if(!Object.keys(s.logs[k]).length)delete s.logs[k]}}
   else if(op.kind==='replaceState'){s=imported(op.state,s.version)}
   else throw statusError(400,'Неизвестное изменение.');
 }
 return s;
}
const reply=(v,status=200,extra={})=>new Response(JSON.stringify(v),{status,headers:{'content-type':'application/json; charset=utf-8','cache-control':'private, no-store, max-age=0','x-content-type-options':'nosniff','vary':'Cookie',...extra}});
// Derive a non-identifying cache partition, scoped to the stable Sites account ID.
async function accountKey(uid){const buffer=await crypto.subtle.digest('SHA-256',new TextEncoder().encode('ritm/visitor/v1:'+uid));return Array.from(new Uint8Array(buffer),b=>b.toString(16).padStart(2,'0')).join('')}
async function read(db,uid){
 const row=await db.prepare('SELECT version, payload FROM habit_states WHERE visitor = ?').bind(uid).first();
 return row?{...JSON.parse(row.payload),version:row.version}:emptyState();
}
async function change(db,uid,ops,baseVersion){
 for(let retry=0;retry<10;retry++){
   const before=await read(db,uid);
   const after=applyOperations(before,ops),data=JSON.stringify({habits:after.habits,logs:after.logs});
   if(new TextEncoder().encode(data).length>DATA_LIMIT)throw statusError(413,'Слишком много данных в одной копии.');
   if(data===JSON.stringify({habits:before.habits,logs:before.logs}))return before;
   if(baseVersion!==undefined&&ops.some(op=>op?.kind==='replaceState')&&baseVersion!==before.version)throw statusError(409,'Список изменился на другом устройстве. Обнови его и повтори импорт.');
   const next=before.version+1;
   const update=before.version===0?await db.prepare('INSERT INTO habit_states (visitor, version, payload) VALUES (?, ?, ?) ON CONFLICT(visitor) DO NOTHING').bind(uid,next,data).run():await db.prepare('UPDATE habit_states SET version = ?, payload = ? WHERE visitor = ? AND version = ?').bind(next,data,uid,before.version).run();
   if(update.meta.changes===1)return {...after,version:next};
 }
 throw statusError(409,'Данные обновляются на другом устройстве. Повтори попытку.');
}
async function jsonBody(req){
 if(Number(req.headers.get('content-length'))>BODY_LIMIT)throw statusError(413,'Слишком большой файл.');
 const reader=req.body?.getReader();if(!reader)throw statusError(400,'Тело запроса пусто.');
 const chunks=[];let length=0;
 while(true){const {done,value}=await reader.read();if(done)break;length+=value.byteLength;if(length>BODY_LIMIT){await reader.cancel();throw statusError(413,'Слишком большой файл.')}chunks.push(value)}
 const all=new Uint8Array(length);let offset=0;for(const c of chunks){all.set(c,offset);offset+=c.length}
 try{return JSON.parse(new TextDecoder().decode(all))}catch{throw statusError(400,'Не удалось прочитать JSON.')}
}
export default {async fetch(req,env){
 try{
 const url=new URL(req.url),path=url.pathname;
 if(path==='/api/state'||path==='/api/ops'){
   const uid=req.headers.get('oai-authenticated-user-id');
   if(!uid||uid.length>512)return reply({error:'Войди в свой аккаунт, чтобы синхронизировать данные.'},401);
   const accountScope=await accountKey(uid);
   if(path==='/api/state'){if(req.method!=='GET')return reply({error:'Метод не поддерживается.'},405,{allow:'GET'});return reply({...await read(env.DB,uid),accountScope})}
   if(req.method!=='POST')return reply({error:'Метод не поддерживается.'},405,{allow:'POST'});
   const origin=req.headers.get('origin');
   if(origin!==url.origin||req.headers.get('sec-fetch-site')==='cross-site')return reply({error:'Запрос должен идти из приложения.'},403);
   if(req.headers.get('content-type')?.split(';')[0].trim().toLowerCase()!=='application/json')return reply({error:'Нужен формат JSON.'},415);
   const body=await jsonBody(req);check(obj(body)&&Array.isArray(body.ops)&&(body.baseVersion===undefined||(Number.isSafeInteger(body.baseVersion)&&body.baseVersion>=0)),'Проверь изменения.');
   if(body.accountScope!==undefined && body.accountScope!==accountScope)return reply({code:'ACCOUNT_CHANGED',error:'Сменился аккаунт. Эти изменения относятся к другому профилю.'},409);
   return reply({...await change(env.DB,uid,body.ops,body.baseVersion),accountScope});
 }
 if(path.startsWith('/api/'))return reply({error:'Не найдено.'},404);
 if(req.method!=='GET'&&req.method!=='HEAD')return new Response(null,{status:405,headers:{allow:'GET, HEAD'}});
 const key=path==='/'?'/index.html':path, item=typeof EMBEDDED_ASSETS!=='undefined'&&Object.hasOwn(EMBEDDED_ASSETS,key)?EMBEDDED_ASSETS[key]:null;
 if(!item)return new Response('Не найдено',{status:404,headers:{'content-type':'text/plain; charset=utf-8','cache-control':'no-store'}});
 const headers={'content-type':item.type,'cache-control':'no-cache','x-ritm-asset':'shell','x-content-type-options':'nosniff','referrer-policy':'strict-origin-when-cross-origin'};
 if(path==='/sw.js')headers['service-worker-allowed']='/';
 const body=req.method==='HEAD'?null:item.binary?Uint8Array.from(atob(item.content),c=>c.charCodeAt(0)):item.content;
 return new Response(body,{headers});
 }catch(e){return reply({error:e.status?e.message:'Не удалось связаться с хранилищем. Попробуй ещё раз.'},e.status||503)}
}};
