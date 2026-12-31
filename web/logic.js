'use strict';
const Ritm = (() => {
 const day = (date=new Date())=>[date.getFullYear(),String(date.getMonth()+1).padStart(2,'0'),String(date.getDate()).padStart(2,'0')].join('-');
 const from = s=>new Date(s+'T12:00:00'), shift=(s,n)=>{const d=from(s);d.setDate(d.getDate()+n);return day(d)};
 const week=s=>shift(s,-((from(s).getDay()+6)%7));
 const due=(h,s)=>s>=h.startDate&&(!h.archivedAt||s<h.archivedAt)&&h.schedule.includes(from(s).getDay());
 const value=(state,h,s)=>Number(state.logs[h.id]?.[s]||0);
 const score=(state,s)=>{const list=state.habits.filter(h=>due(h,s)),total=list.length,done=list.filter(h=>value(state,h,s)>=h.target).length;return {list,total,done,pct:total?Math.round(done*100/total):0}};
 const streak=(state,h,s)=>{let cur=s,n=0;if(!h.schedule.length)return 0;while(cur>=h.startDate){if(due(h,cur)){if(value(state,h,cur)>=h.target)n++;else if(cur!==s)break;}cur=shift(cur,-1);}return n};
 const apply=(base,ops)=>{let state=JSON.parse(JSON.stringify(base));for(const op of ops){if(op.kind==='replaceState'){state={version:state.version,habits:JSON.parse(JSON.stringify(op.state.habits)),logs:JSON.parse(JSON.stringify(op.state.logs))};}if(op.kind==='upsertHabit'){const i=state.habits.findIndex(h=>h.id===op.habit.id);if(i<0)state.habits.push(op.habit);else state.habits[i]=op.habit;}if(op.kind==='setLog'){if(!state.logs[op.habitId])state.logs[op.habitId]={};if(op.value)state.logs[op.habitId][op.date]=op.value;else delete state.logs[op.habitId][op.date];}}return state};
 return {day,from,shift,week,due,value,score,streak,apply};
})();
if(typeof module!=='undefined'&&module.exports)module.exports=Ritm;
