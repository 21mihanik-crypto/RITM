'use strict';
const { app, BrowserWindow, ipcMain, protocol, session, dialog, Menu } = require('electron');
const fs = require('node:fs');
const fsp = fs.promises;
const path = require('node:path');
const os = require('node:os');
const { createStore } = require('./store.cjs');

const APP_URL = 'ritm://app/';
const SCHEME = 'ritm';
const smoke = process.argv.includes('--ritm-smoke-test') && process.env.RITM_SMOKE_TEST === '1';
const markerArg = process.argv.find(x => x.startsWith('--ritm-smoke-result='));
const resultPath = markerArg ? markerArg.slice('--ritm-smoke-result='.length) : process.env.RITM_SMOKE_LOG;
let smokeRoot = null;
if (smoke) {
  try {
    smokeRoot = fs.mkdtempSync(path.join(os.tmpdir(), 'ritm-win-smoke-'));
    const profile = path.join(smokeRoot, 'profile');
    fs.mkdirSync(profile);
    app.setPath('userData', profile);
    app.setPath('sessionData', profile);
  } catch (error) {
    console.error('RITM_WINDOWS_SMOKE_ERROR: disposable profile unavailable');
    app.exit(1);
    process.exit(1);
  }
}
app.setName('Ритм');
// The UI is a modest local application; software rendering avoids GPU-driver startup
// failures without disabling the Chromium renderer sandbox.
app.disableHardwareAcceleration();
protocol.registerSchemesAsPrivileged([{ scheme: SCHEME, privileges: {
  standard: true, secure: true, supportFetchAPI: true, corsEnabled: true
} }]);
const installedAssets = path.join(__dirname, '..', 'web');
const checkoutAssets = path.join(__dirname, '..', '..', 'web');
const assets = fs.existsSync(path.join(installedAssets, 'index.html')) ? installedAssets : checkoutAssets;
const allowedAssets = new Map([
  ['/', ['index.html', 'text/html; charset=utf-8']],
  ['/index.html', ['index.html', 'text/html; charset=utf-8']],
  ['/style.css', ['style.css', 'text/css; charset=utf-8']],
  ['/logic.js', ['logic.js', 'application/javascript; charset=utf-8']],
  ['/app.js', ['app.js', 'application/javascript; charset=utf-8']],
  ['/native-windows.js', ['@renderer', 'application/javascript; charset=utf-8']],
  ['/apple-touch-icon.png', ['apple-touch-icon.png','image/png']],
  ['/icon-192.png', ['icon-192.png','image/png']],
  ['/icon-512.png', ['icon-512.png','image/png']]
]);
const csp = "default-src 'none'; script-src 'self' 'unsafe-inline'; style-src 'self' 'unsafe-inline'; img-src 'self' data: blob:; connect-src 'self'; font-src 'self'; object-src 'none'; frame-src 'none'; base-uri 'none'; form-action 'none'";
let win = null, store = null, folder = null, folderFile = null, syncTimer = null, syncBusy = false, syncAgain = false, stopping = false;
let cloud = { connected:false, syncing:false, pending:false, peerSeen:false, status:'disconnected' };
let smokeFinished = false, nativeDialogOpen = false, startupFailed = false, linkChanging = false;
const commandNames = new Set(['api','importBackup','exportBackup','cloudStatus','cloudPickFolder','cloudSync','cloudDisconnect']);

function trustedURL(input) {
  try {
    const u = new URL(input);
    return u.protocol === 'ritm:' && u.hostname === 'app' && !u.port && !u.username && !u.password &&
      !u.search && ['/', '/index.html'].includes(u.pathname);
  } catch { return false; }
}

async function localResource(request) {
  const u = new URL(request.url);
  if (u.protocol !== 'ritm:' || u.hostname !== 'app' || u.port || u.username || u.password || u.search || request.method !== 'GET')
    return new Response('Недопустимый запрос', { status:403 });
  const spec = allowedAssets.get(u.pathname);
  if (!spec) return new Response('Ресурс не найден', { status:404 });
  let bytes = await fsp.readFile(spec[0] === '@renderer' ? path.join(__dirname, 'renderer.cjs') : path.join(assets, spec[0]));
  // Adapt the bundled response only. The deployed web application remains unchanged.
  if (spec[0] === 'index.html') {
    let html = bytes.toString('utf8')
      .replace('<link rel="manifest" href="/manifest.webmanifest">', '')
      .replace('<script src="/logic.js" defer>', '<script src="/native-windows.js" defer></script><script src="/logic.js" defer>')
      .replace('<div id="app"></div>', '<div id="app"><main id="native-loading" style="margin:12vh auto;max-width:440px;padding:32px;font:inherit;background:var(--panel);border:1px solid var(--line);border-radius:22px"><h2>Открываем Ритм</h2><p style="margin-top:10px;color:var(--muted)">Подготавливаем локальный дневник…</p></main></div>');
    bytes = Buffer.from(html);
  } else if (spec[0] === 'app.js') {
    const script = bytes.toString('utf8')
      .replaceAll('navigator.onLine','true')
      .replaceAll("navigator.serviceWorker.register('/sw.js')",'Promise.resolve()')
      .replaceAll("'Изменения сохранены'","'Сохраняем изменения'")
      .replaceAll("'Копия восстановлена'","'Восстанавливаем копию'");
    bytes = Buffer.from(script);
  }
  return new Response(bytes, { headers: { 'Content-Type':spec[1], 'Cache-Control':'no-store',
    'Content-Security-Policy':csp, 'X-Content-Type-Options':'nosniff', 'Referrer-Policy':'no-referrer' } });
}

function notifyCloud(changed = false) {
  if (win && !win.isDestroyed()) win.webContents.send('ritm:cloud-status', { changed: !!changed });
}
function cloudPacket() { return { ...cloud }; }
async function saveFolder(link) {
  await fsp.mkdir(path.dirname(folderFile), { recursive:true });
  const tmp = folderFile + '.tmp';
  await fsp.writeFile(tmp, JSON.stringify({ folder:link }), { mode:0o600 });
  await fsp.rename(tmp, folderFile);
}
async function loadFolder() {
  if (smoke) return;
  try {
    const data = JSON.parse(await fsp.readFile(folderFile, 'utf8'));
    if (typeof data.folder === 'string' && path.isAbsolute(data.folder)) {
      folder = data.folder;
      cloud = { connected:true,syncing:false,pending:true,peerSeen:false,status:'pending',folder:path.basename(folder) || folder };
    }
  } catch {}
}
async function syncCloud() {
  if (!folder || stopping || smoke || linkChanging || nativeDialogOpen) return cloudPacket();
  if (syncBusy) { syncAgain = true; return cloudPacket(); }
  syncBusy = true;
  cloud.syncing = true;
  notifyCloud();
  let changed = false;
  try {
    const info = await fsp.stat(folder);
    if (!info.isDirectory()) throw new Error('not-directory');
    const result = await store.syncFolder(folder);
    changed = !!result.changed;
    const peerSeen = cloud.peerSeen || !!result.peerSeen;
    cloud = { ...cloud, ...result, connected:true, syncing:false, folder:path.basename(folder) || folder, peerSeen };
    if (result.ok && !result.pending) delete cloud.error;
  } catch {
    cloud = { ...cloud, connected:true,syncing:false,pending:true,status:'permission',
      error:'Папка недоступна. Проверь iCloud Drive или выбери её снова.' };
  } finally {
    syncBusy = false;
    notifyCloud(changed);
    if (syncAgain) { syncAgain = false; setTimeout(syncCloud, 0); }
  }
  return cloudPacket();
}

async function withDialog(action) {
  if (smoke) throw new Error('Системные окна недоступны в тестовом режиме.');
  if (nativeDialogOpen) throw new Error('Закрой предыдущее окно.');
  nativeDialogOpen = true;
  try { return await action(); } finally { nativeDialogOpen = false; }
}
async function chooseFolder() {
  if (syncBusy || linkChanging) throw new Error('Дождись завершения синхронизации.');
  linkChanging = true;
  let result;
  try {
    result = await withDialog(async () => {
      const selection = await dialog.showOpenDialog(win, {
        title:'Подключить папку iCloud Drive', buttonLabel:'Подключить',
        properties:['openDirectory','createDirectory'], ...(folder ? { defaultPath:folder } : {})
      });
      if (selection.canceled || selection.filePaths.length !== 1) return { cancelled:true };
      const picked = selection.filePaths[0];
      if (!(await fsp.stat(picked)).isDirectory()) throw new Error('Выбери папку.');
      await saveFolder(picked);
      folder = picked;
      cloud = { connected:true,syncing:false,pending:true,peerSeen:false,status:'pending',folder:path.basename(folder) || folder };
      return cloudPacket();
    });
  } finally { linkChanging = false; }
  if (result && !result.cancelled) { void syncCloud(); return cloudPacket(); }
  return result;
}
async function disconnectFolder() {
  if (syncBusy || linkChanging) throw new Error('Дождись завершения синхронизации.');
  linkChanging = true;
  try {
    await fsp.unlink(folderFile).catch(e => { if (e.code !== 'ENOENT') throw e; });
    folder = null; syncAgain = false;
    cloud = { connected:false,syncing:false,pending:false,peerSeen:false,status:'disconnected' };
    notifyCloud();
    return cloudPacket();
  } finally { linkChanging = false; }
}
async function nativeImport() {
  return withDialog(async () => {
    const selected = await dialog.showOpenDialog(win, {
      title:'Восстановить дневник', buttonLabel:'Открыть', properties:['openFile'],
      filters:[{name:'Резервная копия Ритма',extensions:['json']}]
    });
    if (selected.canceled || selected.filePaths.length !== 1) return {cancelled:true};
    const file = selected.filePaths[0], stats = await fsp.stat(file);
    if (!stats.isFile() || stats.size > 3_000_000) throw new Error('Файл слишком большой или недоступен.');
    const text = new TextDecoder('utf-8',{fatal:true}).decode(await fsp.readFile(file));
    if (Buffer.byteLength(text,'utf8') > 3_000_000) throw new Error('Копия слишком большая.');
    return {cancelled:false,text};
  });
}
async function nativeExport(payload) {
  const { text, name } = payload;
  if (typeof text !== 'string' || Buffer.byteLength(text,'utf8') > 3_000_000 ||
      typeof name !== 'string' || !/^ritm-\d{4}-\d{2}-\d{2}\.json$/.test(name) || name.length !== 20)
    throw new Error('Некорректная резервная копия.');
  // No path comes from the renderer: the save dialog grants a single explicit destination.
  return withDialog(async () => {
    const selected = await dialog.showSaveDialog(win,{title:'Сохранить резервную копию',defaultPath:name,
      buttonLabel:'Сохранить',filters:[{name:'Резервная копия Ритма',extensions:['json']}]});
    if (selected.canceled || !selected.filePath) return {cancelled:true};
    const temporary = await fsp.mkdtemp(path.join(path.dirname(selected.filePath),'.ritm-export-'));
    try {
      const target = path.join(temporary,'backup.json');
      await fsp.writeFile(target,text,{encoding:'utf8',mode:0o600});
      await fsp.rename(target,selected.filePath);
    } finally { await fsp.rm(temporary,{recursive:true,force:true}).catch(()=>{}); }
    return {cancelled:false};
  });
}
async function dispatch(event, payload) {
  const frame = event.senderFrame;
  if (!win || win.isDestroyed() || event.sender !== win.webContents || !frame ||
      frame.parent !== null || !trustedURL(frame.url))
    throw new Error('Недопустимый источник запроса.');
  if (!payload || typeof payload !== 'object' || Array.isArray(payload) || !commandNames.has(payload.command))
    throw new Error('Неизвестная команда.');
  switch (payload.command) {
    case 'api': {
      const legal = payload.path === '/api/state' && payload.method === 'GET' ||
        payload.path === '/api/ops' && payload.method === 'POST';
      if (!legal || (payload.method === 'POST' && (typeof payload.body !== 'string' || Buffer.byteLength(payload.body,'utf8') > 850_000)))
        return {status:400,body:JSON.stringify({error:'Некорректный запрос.'})};
      const packet = await store.handle({path:payload.path,method:payload.method,body:payload.body});
      if (payload.method === 'POST' && packet.status === 200) void syncCloud();
      return packet;
    }
    case 'importBackup': return nativeImport();
    case 'exportBackup': return nativeExport(payload);
    case 'cloudStatus': return cloudPacket();
    case 'cloudPickFolder': return chooseFolder();
    case 'cloudSync': void syncCloud(); return cloudPacket();
    case 'cloudDisconnect': return disconnectFolder();
  }
}
function startupFailure(error) {
  const msg = error instanceof Error ? error.message : String(error);
  if (smoke) return finishSmoke(false, 'Renderer startup: ' + msg);
  if (startupFailed) return;
  startupFailed = true;
  // Native dialog remains visible even when Chromium itself cannot render.
  dialog.showErrorBox('Не удалось открыть Ритм','Приложение не смогло загрузить интерфейс. Закрой его и попробуй открыть снова. Данные дневника не удалены.');
  if (win && !win.isDestroyed()) win.close();
  else app.quit();
}
async function finishSmoke(ok, detail) {
  if (smokeFinished) return;
  smokeFinished = true;
  const marker = ok ? 'RITM_WINDOWS_SMOKE_OK' : 'RITM_WINDOWS_SMOKE_ERROR';
  const result = { ok, marker, detail, date:new Date().toISOString() };
  try {
    if (resultPath && path.isAbsolute(resultPath)) await fsp.writeFile(resultPath,JSON.stringify(result,null,2),'utf8');
  } catch(error) { console.error(marker,error.message); app.exit(1); return; }
  console.log(marker, detail);
  if (win && !win.isDestroyed()) win.destroy();
  app.exit(ok ? 0 : 1);
}
const delay = ms => new Promise(r => setTimeout(r,ms));
async function waitFor(script, name, ms = 15_000) {
  const until = Date.now()+ms;
  while(Date.now()<until) {
    if (!win || win.isDestroyed()) throw new Error('window closed');
    try { if (await win.webContents.executeJavaScript(script,true)) return; } catch {}
    await delay(150);
  }
  throw new Error('Timeout: '+name);
}
async function runSmoke() {
  if (!smoke) return;
  try {
    await waitFor("!!document.querySelector('.shell') && document.querySelector('h1')?.textContent==='Сегодня' && !!document.querySelector('[data-a=template]') && syncState==='ok'","Today and local journal");
    const safe=await win.webContents.executeJavaScript(`(async()=>{
      if(typeof require!=='undefined'||typeof process!=='undefined'||typeof ipcRenderer!=='undefined')return false;
      let rejected=false, external=false;
      try{await window.ritmWindows.request({command:'arbitraryFileAccess'});}catch{rejected=true;}
      try{await fetch('https://example.invalid/');}catch{external=true;}
      const popup=window.open('https://example.invalid/','_blank');
      return rejected&&external&&popup===null;
    })()`,true);
    if(!safe)throw new Error('renderer security boundary failed');
    // Paint the actual sandboxed packaged renderer and exercise real user entry points.
    await delay(500);
    const image = await win.webContents.capturePage();
    const bitmap = image.toBitmap(), sz=image.getSize(), shades = new Set();
    for(let i=2;i<18;i++) for(let j=2;j<18;j++){
      const x=Math.floor(sz.width*i/20),y=Math.floor(sz.height*j/20),n=(y*sz.width+x)*4;
      if(n+2<bitmap.length)shades.add([bitmap[n]>>5,bitmap[n+1]>>5,bitmap[n+2]>>5].join(':'));
    }
    if (image.isEmpty() || shades.size < 5) throw new Error('window did not paint a useful interface');
    await win.webContents.executeJavaScript("document.querySelector('[data-a=template]').click()",true);
    await waitFor("state.habits.length===1 && syncState==='ok' && !!document.querySelector('[data-a=log]')","create habit");
    await win.webContents.executeJavaScript("document.querySelector('[data-a=log]').click()",true);
    await waitFor("R.value(state,state.habits[0],today())===1 && syncState==='ok'","mark habit");
    const reopened=await createStore({dataRoot:path.join(smokeRoot,'journal')});
    const packet=await reopened.handle({path:'/api/state',method:'GET'});
    const data=JSON.parse(packet.body);
    if (packet.status!==200 || data.habits.length!==1 || !Object.values(data.logs[data.habits[0].id]||{}).includes(1)) throw new Error('persisted mark missing');
    store=reopened;
    await win.webContents.loadURL(APP_URL);
    await waitFor("document.querySelector('h1')?.textContent==='Сегодня' && state.habits.length===1 && R.value(state,state.habits[0],today())===1 && syncState==='ok'","reload persisted state");
    await win.webContents.executeJavaScript("document.querySelector('.sidebar [data-v=stats]').click()",true);
    await waitFor("document.querySelector('h1')?.textContent==='Статистика' && !!document.querySelector('.calendar')","statistics");
    await finishSmoke(true,'Painted Today; sandbox/IPC/external access checked; created and marked habit; reopened on-disk journal; statistics navigation.');
  } catch(error) { await finishSmoke(false,error.message); }
}
function createWindow() {
  win = new BrowserWindow({
    width:1120,height:780,minWidth:880,minHeight:610,show:false,title:'Ритм',backgroundColor:'#f8f7f4',
    icon:path.join(assets,'icon-512.png'),
    webPreferences:{
      preload:path.join(__dirname,'preload.cjs'), sandbox:true,contextIsolation:true,nodeIntegration:false,
      nodeIntegrationInWorker:false,webSecurity:true,allowRunningInsecureContent:false,
      devTools:smoke,spellcheck:false,safeDialogs:true
    }
  });
  win.webContents.setWindowOpenHandler(()=>({action:'deny'}));
  win.webContents.on('will-navigate',(event,url)=>{if(!trustedURL(url))event.preventDefault();});
  win.webContents.on('will-redirect',(event,url)=>{if(!trustedURL(url))event.preventDefault();});
  win.webContents.on('did-fail-load',(_event, code, description, _url, isMain)=>{
    if(isMain && code!==-3)startupFailure(description);
  });
  win.webContents.on('render-process-gone',(_event, details)=>startupFailure(details.reason||'renderer stopped'));
  win.once('ready-to-show',()=>{if(!win.isDestroyed())win.show();});
  win.webContents.once('did-finish-load',()=>{
    if (!win.isDestroyed()) win.show();
    if (smoke) void runSmoke();
  });
  win.on('focus',()=>void syncCloud());
  win.on('closed',()=>{win=null;});
  win.loadURL(APP_URL).catch(startupFailure);
  setTimeout(()=>{
    if(win && !win.isDestroyed() && !win.isVisible()){
      if(smoke)void finishSmoke(false,'window never showed');
      else startupFailure('startup timeout');
    }
  },18_000).unref();
}
if (!smoke && !app.requestSingleInstanceLock()) {
  app.quit();
} else {
  app.on('second-instance',()=>{if(win&&!win.isDestroyed()){if(win.isMinimized())win.restore();win.show();win.focus();}});
  app.whenReady().then(async()=>{
    Menu.setApplicationMenu(null);
    await protocol.handle(SCHEME,async request=>{
      try{return await localResource(request)}catch{return new Response('Файл приложения недоступен',{status:500});}
    });
    const partition=session.defaultSession;
    partition.setPermissionRequestHandler((_contents,_permission,callback)=>callback(false));
    partition.setPermissionCheckHandler(()=>false);
    partition.webRequest.onBeforeRequest((details,callback)=>{
      let cancel=true;try{cancel=['http:','https:','ws:','wss:'].includes(new URL(details.url).protocol);}catch{}
      callback({cancel});
    });
    const dataRoot = smoke ? path.join(smokeRoot,'journal') : path.join(app.getPath('userData'),'journal-v1');
    store = await createStore({ dataRoot });
    folderFile = path.join(dataRoot,'cloud-folder-v1.json');
    await loadFolder();
    ipcMain.handle('ritm:request',dispatch);
    createWindow();
    if(!smoke){syncTimer=setInterval(()=>{if(win&&!win.isDestroyed()&&!win.isMinimized())void syncCloud();},10_000);void syncCloud();}
  }).catch(startupFailure);
}
app.on('before-quit',()=>{stopping=true;if(syncTimer)clearInterval(syncTimer);});
app.on('window-all-closed',()=>{if(!smoke)app.quit();});
app.on('quit',()=>{if(smokeRoot)try{fs.rmSync(smokeRoot,{recursive:true,force:true});}catch{}});
