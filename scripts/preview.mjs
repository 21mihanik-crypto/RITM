// Managed preview entry only. Preview dummy identity/database never ship to the hosted Worker.
import http from 'node:http';import {readFile,stat} from 'node:fs/promises';import {fileURLToPath} from 'node:url';
import {localStore} from './preview-sqlite.mjs';
import './build.mjs';
const params=process.argv.slice(2),arg=(s)=>params.includes(s)?params[params.indexOf(s)+1]:params.find(v=>v.startsWith(s+'='))?.slice(s.length+1);
const port=Number(arg('--port')||process.env.PORT||5173);
const host=arg('--host')||process.env.HOST||'0.0.0.0';
const db=localStore();let current,stamp;
const compiled=new URL('../dist/server/index.js',import.meta.url);
async function load(){const fileStamp=(await stat(compiled)).mtimeMs;if(stamp!==fileStamp){const source=await readFile(compiled,'utf8');current=(await import('data:text/javascript;base64,'+Buffer.from(source).toString('base64'))).default;stamp=fileStamp}return current}
http.createServer(async (req,res)=>{try{
 const forwardedHost=String(req.headers['x-forwarded-host']||req.headers.host||'localhost').split(',')[0].trim(),proto=String(req.headers['x-forwarded-proto']||'http').split(',')[0].trim();
 const url=new URL(req.url,proto+'://'+forwardedHost);
 const headers=new Headers();for(const [name,val] of Object.entries(req.headers))if(val&&!Array.isArray(val))headers.set(name,val);
 headers.set('oai-authenticated-user-id','ritm-local-preview');
 // The Sites proxy may rewrite Host but browser-origin checks must use the UI origin for this local mock.
 if(headers.has('origin')&&headers.get('sec-fetch-site')==='same-origin'){const o=new URL(headers.get('origin'));url.protocol=o.protocol;url.host=o.host}
 const webReq=new Request(url,{method:req.method,headers,...((req.method==='GET'||req.method==='HEAD')?{}:{body:req,duplex:'half'})});
 const response=await (await load()).fetch(webReq,{DB:db});res.writeHead(response.status,Object.fromEntries(response.headers));res.end(Buffer.from(await response.arrayBuffer()));
 }catch{res.writeHead(500,{'content-type':'text/plain'});res.end('Local preview error.')} }).listen(port,host,()=>console.log('Ritm managed preview ready on '+host+':'+port));
