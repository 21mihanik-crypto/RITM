import {readFile,writeFile,mkdir,readdir,copyFile} from 'node:fs/promises';
import {resolve,dirname,join,relative,extname} from 'node:path';
import {fileURLToPath} from 'node:url';
import {createHash} from 'node:crypto';
const root=resolve(dirname(fileURLToPath(import.meta.url)),'..'),web=join(root,'web'),dist=join(root,'dist');
const mimes={'.html':'text/html; charset=utf-8','.js':'text/javascript; charset=utf-8','.css':'text/css; charset=utf-8','.webmanifest':'application/manifest+json; charset=utf-8','.png':'image/png','.svg':'image/svg+xml','.ico':'image/x-icon','.json':'application/json; charset=utf-8','.woff2':'font/woff2'};
async function walk(dir){let out=[];for(const entry of await readdir(dir,{withFileTypes:true})){if(entry.name.startsWith('.'))continue;let path=join(dir,entry.name);if(entry.isDirectory())out.push(...await walk(path));else if(entry.isFile())out.push(path)}return out}
const assets={},digest=createHash('sha256');
for(const f of (await walk(web)).sort()){const ext=extname(f),type=mimes[ext];if(!type)throw Error('Unsupported web asset: '+f);const bytes=await readFile(f),binary=ext==='.png'||ext==='.ico'||ext==='.woff2',name='/'+relative(web,f);assets[name]={type,binary,content:bytes.toString(binary?'base64':'utf8')};digest.update(name).update(bytes)}
if(!assets['/index.html']||!assets['/sw.js'])throw Error('Missing web app shell');
const urls=['/',...Object.keys(assets).filter(k=>k!=='/sw.js')];assets['/sw.js'].content=assets['/sw.js'].content.replaceAll('__BUILD_ID__',digest.digest('hex').slice(0,16)).replace('__STATIC_URLS__',JSON.stringify(urls));
for(const d of ['server','.openai','drizzle'])await mkdir(join(dist,d),{recursive:true});
const server=(await readFile(join(root,'worker/index.js'),'utf8')).replace('export function applyOperations(','function applyOperations(');
await writeFile(join(dist,'server/index.js'),'const EMBEDDED_ASSETS='+JSON.stringify(assets)+';\n'+server);
await copyFile(join(root,'.openai/hosting.json'),join(dist,'.openai/hosting.json'));
for(const f of await readdir(join(root,'drizzle')))if(f.endsWith('.sql'))await copyFile(join(root,'drizzle',f),join(dist,'drizzle',f));
console.log('Built '+Object.keys(assets).length+' assets + Worker and migrations.');
