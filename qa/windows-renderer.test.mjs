import {test} from 'node:test';import assert from 'node:assert/strict';import {createRequire} from 'node:module';import {readFile,mkdtemp,rm,access,writeFile} from 'node:fs/promises';import {tmpdir} from 'node:os';import path from 'node:path';import {fileURLToPath} from 'node:url';import vm from 'node:vm';
const require=createRequire(import.meta.url);let playwright;try{playwright=require('playwright')}catch{}
const root=fileURLToPath(new URL('../',import.meta.url)),srcDir=path.join(root,'windows','src'),webDir=path.join(root,'web');
let chromiumPath=process.env.CHROMIUM_PATH||null; if(!chromiumPath && playwright){for(const candidate of [playwright.chromium.executablePath(),...(process.platform==='linux'?['/usr/lib/chromium/chromium','/opt/codex/browsers/chromium/chromium']:[])]){try{await access(candidate);chromiumPath=candidate;break}catch{}}}let browserAvailable=!!playwright&&!!chromiumPath;try{if(browserAvailable)await access(chromiumPath)}catch{browserAvailable=false;}
const {createStore}=require('../windows/src/store.cjs');
// Exercise Microsoft's/Apple's same local browser UI through real Chromium, plus actual Windows store.
// Chromium cannot register Electron's ritm: scheme; the route adapter below maps only that origin to test HTTP.
// GitHub's mandatory packaged.exe smoke separately proves Electron protocol/IPC/sandbox/runtime on Windows.
test('real Chromium renders Windows adapter, creates/marks, reopens disk store, navigates stats and connects/disconnects private folder', {skip:!browserAvailable,timeout:35000}, async()=>{
 const work=await mkdtemp(path.join(tmpdir(),'ritm-win-renderer-qa-'));let browser;
 try {
  const main=await readFile(path.join(srcDir,'main.cjs'),'utf8');
  const table=main.slice(main.indexOf('const allowedAssets ='),main.indexOf('let win = null'));
  const localResource=main.slice(main.indexOf('async function localResource('),main.indexOf('\nfunction notifyCloud('));
  assert.ok(table.includes('Content-Security-Policy')||table.includes('const csp'));assert.ok(localResource.includes('native-windows.js'));
  const fsp=await import('node:fs/promises');const local=vm.runInNewContext(`${table}\n${localResource}\nlocalResource`,{Map,URL,Response,Buffer,path,assets:webDir,__dirname:srcDir,fsp});
  const userData=path.join(work,'disposable');let store=await createStore({dataRoot:userData});let cloud={connected:false,syncing:false,pending:false,status:'disconnected',peerSeen:false};let backupText;const calls=[];let unexpected=[];
  browser=await playwright.chromium.launch({executablePath:chromiumPath,headless:true,args:['--no-sandbox','--disable-dev-shm-usage']});const page=await browser.newPage({viewport:{width:1120,height:780}});page.on('pageerror',e=>unexpected.push(String(e)));
  await page.exposeBinding('__ritmQARequest',async(_source,p)=>{
   calls.push(p.command);if(p.command==='api')return store.handle(p);
   if(p.command==='cloudStatus')return cloud;
   if(p.command==='cloudPickFolder'){cloud={connected:true,syncing:false,pending:true,status:'pending',folder:'Ритм'};return cloud;}
   if(p.command==='cloudSync'){cloud={...cloud,pending:false,status:'synced',peerSeen:true};return cloud;}
   if(p.command==='cloudDisconnect'){cloud={connected:false,syncing:false,pending:false,status:'disconnected'};return cloud;}
   if(p.command==='exportBackup'){backupText=p.text;return {cancelled:false};}
   if(p.command==='importBackup')return {cancelled:false,text:backupText};
   throw new Error('unknown command');
  });
  await page.addInitScript(()=>{window.ritmWindows={request:payload=>window.__ritmQARequest(payload),onCloudStatus:callback=>{window.__qaCloudChanged=callback}}});
  await page.route('**/*',async route=>{
   const url=new URL(route.request().url());if(url.origin!=='http://ritm.test'){await route.abort();return;}
   const original=await local({url:'ritm://app'+url.pathname+url.search,method:route.request().method()});let body=Buffer.from(await original.arrayBuffer());
   if(url.pathname==='/native-windows.js')body=Buffer.from(body.toString('utf8').replaceAll("location.protocol === 'ritm:' && location.hostname === 'app'","location.protocol === 'http:' && location.hostname === 'ritm.test'").replaceAll("url.protocol === 'ritm:' && url.hostname === 'app'","url.protocol === 'http:' && url.hostname === 'ritm.test'").replaceAll("url.protocol==='ritm:' && url.hostname==='app'","url.protocol==='http:' && url.hostname==='ritm.test'"));
   await route.fulfill({status:original.status,headers:Object.fromEntries(original.headers),body});
  });
  await page.goto('http://ritm.test/');await page.waitForFunction(()=>document.querySelector('h1')?.textContent==='Сегодня' && document.querySelector('.shell') && typeof syncState!=='undefined' && syncState==='ok');
  await page.locator('[data-a=template]').first().click();await page.waitForFunction(()=>state.habits.length===1&&syncState==='ok');const id=await page.evaluate(()=>state.habits[0].id);
  await page.locator('[data-a=log]').first().click();await page.waitForFunction(()=>R.value(state,state.habits[0],today())===1&&syncState==='ok');
  const screenshot=await page.screenshot();assert.ok(screenshot.length>10000,'painted real browser screenshot');
  store=await createStore({dataRoot:userData});await page.reload();await page.waitForFunction(()=>document.querySelector('h1')?.textContent==='Сегодня' && R.value(state,state.habits[0],today())===1&&syncState==='ok');
  assert.equal(await page.evaluate(()=>state.habits[0].id),id);
  await page.locator('.sidebar [data-v=stats]').click();await page.getByRole('heading',{name:'Статистика'}).waitFor();assert.ok(await page.locator('.calendar').isVisible());
  await page.locator('.sidebar [data-v=settings]').click();await page.getByRole('heading',{name:'iCloud Drive'}).waitFor();await page.getByRole('button',{name:'Подключить iCloud Drive'}).click();await page.getByText('Ожидаем данные папки',{exact:true}).waitFor();
  await page.getByRole('button',{name:'Выбрать папку'}).click();await page.getByRole('heading',{name:'Сменить папку?'}).waitFor();await page.locator('#dialog [data-a=close]').click();
  await page.locator('[data-a=winCloudRetry]').click();await page.getByText('Получены данные другого устройства',{exact:true}).waitFor();
  await page.locator('[data-a=export]').click();await page.waitForFunction(()=>document.querySelector('#notify')?.textContent.includes('Резервная копия'));assert.equal(JSON.parse(backupText).habits[0].id,id);
  await page.locator('[data-a=winCloudDisconnect]').click();await page.getByText('Не подключено',{exact:true}).waitFor();assert.equal(await page.evaluate(()=>state.habits.length),1);
  assert.equal(await page.evaluate(async()=>{try{await fetch('https://unapproved.example/');return 'network'}catch{return 'blocked'}}),'blocked');assert.deepEqual(unexpected,[]);
 } finally {if(browser)await browser.close();await rm(work,{recursive:true,force:true})}
});
