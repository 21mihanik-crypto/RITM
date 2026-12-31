'use strict';
const {isDeepStrictEqual}=require('node:util');
const BODY_LIMIT=850_000, DATA_LIMIT=750_000, MAX_HABITS=240, MAX_LOGS=55_000;
class StoreError extends Error {constructor(status,message,code){super(message);this.status=status;this.code=code}}
const check=(ok,message,status=400)=>{if(!ok)throw new StoreError(status,message)};
const isObject=x=>x!==null && typeof x==='object' && !Array.isArray(x);
const validID=x=>typeof x==='string' && /^[a-zA-Z0-9_-]{1,96}$/.test(x) && !Object.hasOwn(Object.prototype,x) && x!=='prototype';
const validDate=x=>{
 if(typeof x!=='string'||!/^\d{4}-\d\d-\d\d$/.test(x)||x<'1970-01-01'||x>'2200-12-31')return false;
 const [y,m,d]=x.split('-').map(Number),leap=y%4===0&&(y%100!==0||y%400===0);
 return m>=1&&m<=12&&d>=1&&d<=[31,leap?29:28,31,30,31,30,31,31,30,31,30,31][m-1];
};
const validText=(x,max,required=false)=>typeof x==='string'&&x.length<=max&&(!required||!!x.trim())&&!/[\u0000-\u0008\u000b\u000c\u000e-\u001f]/.test(x);
const qty=n=>Number.isSafeInteger(n)&&n>=0&&n<=1_000_000;
const byteLength=v=>Buffer.byteLength(JSON.stringify(v),'utf8');
function habit(h) {
 check(isObject(h)&&validID(h.id)&&validText(h.name,120,true)&&validText(h.icon,64,true)&&validText(h.color,64,true),'Некорректная привычка.');
 check(Array.isArray(h.schedule)&&h.schedule.length>0&&h.schedule.length<=7&&h.schedule.every(n=>Number.isInteger(n)&&n>=0&&n<=6)&&new Set(h.schedule).size===h.schedule.length,'Выбери дни недели.');
 check(qty(h.target)&&h.target>0&&validText(h.unit,60)&&validText(h.note,1600)&&validDate(h.startDate)&&(h.archivedAt===null||h.archivedAt===undefined||(validDate(h.archivedAt)&&h.archivedAt>=h.startDate)),'Проверь цель или даты.');
 return {id:h.id,name:h.name.trim(),icon:h.icon,color:h.color,schedule:[...h.schedule],target:h.target,unit:h.unit,note:h.note,startDate:h.startDate,archivedAt:h.archivedAt??null};
}
function contents(s) {
 check(isObject(s)&&Array.isArray(s.habits)&&s.habits.length<=MAX_HABITS&&isObject(s.logs),'Некорректный дневник.');
 const habits=s.habits.map(habit),ids=new Set(habits.map(h=>h.id)),logs={};let count=0;
 check(ids.size===habits.length,'Привычки повторяются.');
 for(const [id,days] of Object.entries(s.logs)){
  check(validID(id)&&ids.has(id)&&isObject(days),'Некорректные отметки.');
  for(const [d,v] of Object.entries(days)){
   check(++count<=MAX_LOGS&&validDate(d)&&qty(v),'Некорректные отметки.');
   if(v>0)(logs[id]??={})[d]=v;
  }
 }
 const out={habits,logs};check(byteLength(out)<=DATA_LIMIT,'Дневник слишком большой.',413);return out;
}
function applyOperations(before,ops){
 check(Array.isArray(ops)&&ops.length>0&&ops.length<=250,'Некорректные изменения.');
 let next=structuredClone(before);
 for(const op of ops){
  check(isObject(op),'Некорректное изменение.');
  switch(op.kind){
   case 'upsertHabit': {const h=habit(op.habit),i=next.habits.findIndex(x=>x.id===h.id);if(i<0){check(next.habits.length<MAX_HABITS,'Достигнут предел привычек.');next.habits.push(h);}else next.habits[i]=h;break;}
   case 'setLog': {const id=op.habitId,d=op.date,v=op.value;check(validID(id)&&next.habits.some(h=>h.id===id)&&validDate(d)&&qty(v),'Некорректная отметка.');if(v>0)(next.logs[id]??={})[d]=v;else if(next.logs[id]){delete next.logs[id][d];if(!Object.keys(next.logs[id]).length)delete next.logs[id];}break;}
   case 'replaceState': next=contents(op.state);break;
   default: throw new StoreError(400,'Неизвестное изменение.');
  }
 }
 return contents(next);
}
module.exports={StoreError,check,isObject,validID,validDate,qty,byteLength,habit,contents,applyOperations,isDeepStrictEqual,BODY_LIMIT,DATA_LIMIT};
