// Test/managed-preview adapter only. Never bundled or imported by the production Worker.
import {DatabaseSync} from 'node:sqlite';
import {readFileSync} from 'node:fs';
const migration=new URL('../drizzle/0000_habit_states.sql',import.meta.url);
export function localStore(path=':memory:'){
 const db=new DatabaseSync(path);db.exec(readFileSync(migration,'utf8'));
 return {close:()=>db.close(),prepare(sql){const stmt=db.prepare(sql);return {bind(...args){return {async first(){return stmt.get(...args)||null},async run(){return {meta:{changes:stmt.run(...args).changes}}}}}}}};
}
