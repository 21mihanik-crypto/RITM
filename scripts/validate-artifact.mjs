import assert from 'node:assert/strict';import {readFile} from 'node:fs/promises';
const artifact=new URL('../dist/server/index.js',import.meta.url),source=await readFile(artifact,'utf8'),mod=await import('data:text/javascript;base64,'+Buffer.from(source).toString('base64'));
assert.deepEqual(Object.keys(mod),['default']);assert.equal(typeof mod.default?.fetch,'function');const manifest=JSON.parse(await readFile(new URL('../dist/.openai/hosting.json',import.meta.url),'utf8'));assert.equal(manifest.d1,'DB');
const sql=await readFile(new URL('../dist/drizzle/0000_habit_states.sql',import.meta.url),'utf8');assert.match(sql,/CREATE TABLE/);
for(const [p,mime] of [['/','text/html'],['/manifest.webmanifest','application/manifest+json'],['/style.css','text/css'],['/app.js','text/javascript'],['/logic.js','text/javascript'],['/sw.js','text/javascript'],['/icon-192.png','image/png'],['/icon-512.png','image/png'],['/apple-touch-icon.png','image/png']]){
 let r=await mod.default.fetch(new Request('https://ritm.test'+p),{});assert.equal(r.status,200,p);assert.ok(r.headers.get('content-type').includes(mime),p);
 if(p==='/sw.js')assert.ok(!(await r.text()).includes('__BUILD_ID__'));
 if(p==='/manifest.webmanifest')assert.equal((await r.json()).display,'standalone');
}
console.log('Validated standalone manifest, 9 routes and MIME types, ESM fetch, D1 config and migration.');
