import test from 'node:test';import assert from 'node:assert/strict';import {readFile} from 'node:fs/promises';import vm from 'node:vm';import {webcrypto} from 'node:crypto';import {applyOperations} from '../worker/index.js';
const project=await readFile(new URL('../native/Ritm.xcodeproj/project.pbxproj',import.meta.url),'utf8');
if(!project.includes('WebShell.swift')) {
  test('legacy WebKit-specific tests are retired; native SwiftUI runtime uses qa/run-native-smoke.sh',{skip:true},()=>{});
} else {
const texts=await Promise.all(['native/Shared/NativeBridge.js','web/logic.js','web/app.js'].map(f=>readFile(new URL('../'+f,import.meta.url),'utf8')));
// Apply exactly the string rewrites found in BundleScheme's Swift handler, not a second implementation.
const shell=await readFile(new URL('../native/Shared/WebShell.swift',import.meta.url),'utf8');
const substitutions=[...shell.matchAll(/script = script\.replacingOccurrences\(of: ("(?:[^"\\]|\\.)*"), with: ("(?:[^"\\]|\\.)*")\)/g)];
for(const [,from,to] of substitutions)texts[2]=texts[2].replaceAll(JSON.parse(from),JSON.parse(to));
const pause=()=>new Promise(r=>setImmediate(r));
function localDevice(){const scope='ritm-native-private-v1',items={},calls=[],exports=[],io={};let journal={version:0,habits:[],logs:{}},cloud={connected:false,syncing:false,pending:false,status:'disconnected'};return {items,calls,exports,io,get cloud(){return cloud},get journal(){return journal},async handle(req){calls.push(req);switch(req.command){case 'storageSet':items[req.key]=req.value;return {};case 'storageRemove':delete items[req.key];return {};case 'api':{if(req.path==='/api/state')return {status:200,body:JSON.stringify({...journal,accountScope:scope})};const {ops,accountScope,baseVersion}=JSON.parse(req.body);if(accountScope!==scope)return {status:409,body:'{"code":"ACCOUNT_CHANGED"}'};if(ops.some(o=>o.kind==='replaceState')&&baseVersion!==journal.version)return {status:409,body:'{"error":"stale"}'};let next=applyOperations(journal,ops);if(JSON.stringify(journal)!==JSON.stringify(next))next.version++;journal=next;return {status:200,body:JSON.stringify({...journal,accountScope:scope})}}case 'exportBackup':exports.push(req);return {};case 'importBackup':return io.nextBackup===undefined?{cancelled:true}:{text:io.nextBackup};case 'cloudStatus':return {...cloud};case 'cloudPickFolder':if(io.cancelFolder)return {cancelled:true};cloud={connected:true,syncing:false,pending:true,status:'pending',folder:'Ритм'};return {...cloud};case 'cloudSync':if(cloud.connected)cloud={...cloud,status:io.providerOffline?'permission':'ready',pending:!!io.providerOffline,peerSeen:!io.providerOffline};return {...cloud};case 'cloudDisconnect':cloud={connected:false,syncing:false,pending:false,status:'disconnected'};return {...cloud};default:throw Error(req.command)}}}}
function mount(device,{protocol='ritm:',host='app',opaque=false}={}){
 const nodes=new Map(),winEvents={},docEvents={},timers=new Set(),network=[];
 function element(id){if(nodes.has(id))return nodes.get(id);const n={innerHTML:'',textContent:'',dataset:{},style:{},querySelector:key=>element(key),addEventListener(){},setAttribute(){},showModal(){this.open=true},close(){this.open=false}};nodes.set(id,n);return n;}
 const document={documentElement:{dataset:{}},querySelector:id=>id.includes('.workspace')?null:element(id),querySelectorAll:()=>[],createElement:()=>element('_anchor'),addEventListener:(k,f,capture)=>{(docEvents[k]??=[])[capture===true?0:1]=f;},hidden:false};
 const c=vm.createContext({console,structuredClone,Intl,Blob,TextEncoder,Date,Promise,Math,Error,URL,AbortController,DOMException,Response,document,navigator:{onLine:false},location:{hash:'',href:protocol+'//'+host+'/',origin:protocol+'//'+host,protocol,hostname:host},history:{replaceState(){}},fetch:async(resource)=>{network.push(resource);throw Error('network used')},crypto:webcrypto,MutationObserver:class {observe(){}},Node:{TEXT_NODE:3},webkit:{messageHandlers:{ritmNative:{postMessage:body=>device.handle(body)}}},__RITM_NATIVE_STORAGE__:{...device.items},addEventListener:(k,f,capture)=>{(winEvents[k]??=[])[capture===true?0:1]=f},scrollTo(){},setTimeout(f,n,...args){if(n<80){const t=setTimeout(()=>f(...args),n);timers.add(t);return t}return -1},clearTimeout,setInterval(){}});
 vm.runInContext('window=globalThis;',c);if(opaque)vm.runInContext("Object.defineProperty(window,'localStorage',{get(){throw new Error('opaque storage')},configurable:false});Object.defineProperty(navigator,'onLine',{get(){return false},configurable:false});Object.defineProperty(navigator,'serviceWorker',{get(){throw new Error('opaque worker')},configurable:false});history.replaceState=()=>{throw Error('opaque history')};",c);for(const script of texts)vm.runInContext(script,c);
 const run=x=>vm.runInContext(x,c);function click(a,extra={}){let stopped=false;const ev={target:{closest:()=>({dataset:{a,...extra},disabled:false})},preventDefault(){},stopImmediatePropagation(){stopped=true}};for(const f of docEvents.click){if(stopped)break;f?.(ev)}}
 return {run,click,network,element,emit(name,event={}){for(const f of winEvents[name]||[])f?.(event)},emitDocument(name,event={}){for(const f of docEvents[name]||[])f?.(event)},async settle(){for(let i=0;i<12;i++){await pause();await new Promise(r=>setTimeout(r,1))}},dispose(){for(const t of timers)clearTimeout(t)}};
}
test('native bridge: first-ever launch in airplane mode, local state/counter operations, persistence across process restart, no network',async()=>{
 const device=localDevice(),one=mount(device);await one.settle();assert.equal(one.run('state.habits.length'),0);assert.equal(one.run('navigator.onLine'),true);
 one.click('template',{i:'1'});await one.settle();const id=one.run('state.habits[0].id');one.click('log',{id});await one.settle();assert.equal(one.run('R.value(state,state.habits[0],today())'),1);assert.equal(one.network.length,0);one.dispose();
 const two=mount(device);await two.settle();assert.equal(two.run('R.value(state,state.habits[0],today())'),1);two.click('undo');two.click('log',{id});await two.settle();assert.equal(two.run('R.value(state,state.habits[0],today())'),0);assert.equal(two.network.length,0);two.dispose();
});
test('native bridge: native backup commands transfer standard JSON between independent devices; import remains confirmed',async()=>{
 const mac=localDevice(),phone=localDevice(),m=mount(mac),p=mount(phone);await Promise.all([m.settle(),p.settle()]);m.click('template',{i:'2'});await m.settle();m.click('export');await m.settle();const backup=JSON.parse(mac.exports[0].text);assert.equal(backup.format,'ritm-backup');assert.equal(backup.habits[0].name,'Чтение');assert.match(mac.exports[0].name,/^ritm-.*\.json$/);
 phone.io.nextBackup=mac.exports[0].text;p.click('import');await p.settle();assert.equal(p.run('state.habits.length'),0);assert.ok(p.run('dlg.open'));p.click('restore');await p.settle();assert.equal(phone.journal.habits[0].id,mac.journal.habits[0].id);assert.equal(p.network.length,0);m.dispose();p.dispose();
});
test('native bridge rejects external fetch and never forwards network origin to native storage',async()=>{
 const device=localDevice(),c=mount(device);await c.settle();await assert.rejects(c.run(`fetch('https://outside.example/data')`));assert.equal(c.network.length,0);assert.ok(device.calls.every(c=>!c.path||c.path.startsWith('/api/')));c.dispose();
});

test('native BundleScheme rewrites withstand opaque WebKit storage/history/network getters',async()=>{
 const device=localDevice(),c=mount(device,{opaque:true});await c.settle();assert.equal(c.run('state.habits.length'),0);c.click('template',{i:'1'});await c.settle();c.click('nav',{v:'stats'});assert.equal(c.run('tab'),'stats');assert.equal(device.journal.habits.length,1);assert.equal(c.network.length,0);c.dispose();
});


test('native iCloud setup, pending/offline status, confirmed folder switch and disconnect preserve local diary',async()=>{
 const device=localDevice(),c=mount(device);await c.settle();c.emitDocument('DOMContentLoaded');await c.settle();assert.equal(c.element('.provider-state').textContent,'Не подключено');
 c.click('template',{i:'1'});await c.settle();const habitID=c.run('state.habits[0].id');c.click('nativeCloudPick');await c.settle();assert.equal(device.cloud.connected,true);assert.equal(c.element('.provider-state').textContent,'Ожидаем данные папки');
 const firstPick=device.calls.filter(x=>x.command==='cloudPickFolder').length;c.click('nativeCloudPick');assert.ok(c.run('dlg.open'));assert.equal(device.calls.filter(x=>x.command==='cloudPickFolder').length,firstPick);c.click('close');c.click('nativeCloudPick');c.click('nativeCloudConfirmPick');await c.settle();assert.equal(device.calls.filter(x=>x.command==='cloudPickFolder').length,firstPick+1);
 device.io.providerOffline=true;c.click('nativeCloudRetry');await c.settle();assert.equal(c.element('.provider-state').textContent,'Папка недоступна');c.click('log',{id:habitID});await c.settle();assert.equal(c.run('R.value(state,state.habits[0],today())'),1);
 device.io.providerOffline=false;c.click('nativeCloudRetry');await c.settle();assert.match(c.element('.provider-state').textContent,/данные другого устройства/);c.click('nativeCloudDisconnect');await c.settle();assert.equal(c.element('.provider-state').textContent,'Не подключено');assert.equal(c.run('state.habits.length'),1);assert.equal(c.network.length,0);c.dispose();
});
test('a native cloud-change event refreshes the visible journal without a user pressing sync',async()=>{
 const device=localDevice(),c=mount(device);await c.settle();c.emitDocument('DOMContentLoaded');await c.settle();c.click('nativeCloudPick');await c.settle();c.click('template',{i:'1'});await c.settle();const remote={...device.journal.habits[0],id:'from-phone',name:'Сербский'};device.journal.habits.push(remote);device.journal.version++;const gets=device.calls.filter(x=>x.command==='api'&&x.method==='GET').length;c.emit('ritmcloudstatus',{detail:{changed:true}});await c.settle();assert.equal(c.run('state.habits.some(h=>h.id==="from-phone")'),true);assert.ok(device.calls.filter(x=>x.command==='api'&&x.method==='GET').length>gets);c.dispose();
});

}
