/* Loaded only from the packaged ritm://app origin. No remote or Node APIs. */
(() => {
  'use strict';
  const native = window.ritmWindows;
  const nativeURL = location.protocol === 'ritm:' && location.hostname === 'app';
  const bootError = message => {
    const app = document.getElementById('app');
    if (!app || app.querySelector('.shell')) return;
    app.innerHTML = '<main style="margin:12vh auto;max-width:460px;padding:32px;border-radius:22px;background:var(--panel);border:1px solid var(--line)"><h2>Не удалось открыть дневник</h2><p id="native-error-message" style="margin:12px 0;color:var(--muted)"></p><button type="button" class="btn primary" id="native-retry">Попробовать снова</button></main>';
    document.getElementById('native-error-message').textContent = message;
    document.getElementById('native-retry').addEventListener('click',()=>location.reload());
  };
  if (!native || !nativeURL) {
    document.addEventListener('DOMContentLoaded',()=>bootError('Локальный мост приложения недоступен.'),{once:true});
    return;
  }
  const send = body => native.request(body);
  let fatalSeen = false;
  const startupError = () => {
    fatalSeen = true;
    if (document.readyState !== 'loading') bootError('Не удалось загрузить интерфейс. Данные дневника не изменены.');
  };
  window.addEventListener('error',startupError);
  window.addEventListener('unhandledrejection',startupError);
  document.addEventListener('DOMContentLoaded',()=>{
    if(fatalSeen) bootError('Не удалось загрузить интерфейс. Данные дневника не изменены.');
    setTimeout(()=>{const root=document.getElementById('app');if(root && (root.querySelector('#native-loading') || !root.children.length))bootError('Интерфейс не ответил. Попробуй перезапустить приложение.');},12_000);
  },{once:true});

  // Offline journal access is via the narrow IPC API, not network or HTTP.
  try { Object.defineProperty(navigator,'onLine',{get:()=>true,configurable:true}); } catch {}
  window.addEventListener('offline',event=>event.stopImmediatePropagation(),true);
  window.addEventListener('online',event=>event.stopImmediatePropagation(),true);
  const originalFetch = window.fetch.bind(window);
  window.fetch = async (resource, init = {}) => {
    const raw = typeof resource === 'string' || resource instanceof URL ? resource : resource.url;
    const url = new URL(raw,location.href);
    if (url.protocol === 'ritm:' && url.hostname === 'app' && !url.search && ['/api/state','/api/ops'].includes(url.pathname)) {
      if(init.signal?.aborted)throw new DOMException('Запрос отменён','AbortError');
      const packet=await send({command:'api',path:url.pathname,method:String(init.method||'GET').toUpperCase(),...(typeof init.body==='string'?{body:init.body}:{})});
      return new Response(packet.body,{status:packet.status,headers:{'Content-Type':'application/json; charset=utf-8','Cache-Control':'no-store'}});
    }
    if(url.protocol==='ritm:' && url.hostname==='app' || url.protocol==='blob:')return originalFetch(resource,init);
    throw new TypeError('Встроенный дневник не подключается к сторонним сайтам.');
  };
  const note = text => { if(typeof toast === 'function')toast(text); };
  let cloud = {connected:false,syncing:false,pending:false,status:'disconnected',peerSeen:false};

  async function refreshCloud() {
    try { const result=await send({command:'cloudStatus'}); if(result && typeof result.connected==='boolean')cloud=result; decorate(); } catch {}
  }
  async function cloudAction(command) {
    try { const result=await send({command}); if(result && typeof result.connected==='boolean')cloud=result; decorate(); }
    catch(error){note(command==='cloudPickFolder'?'Не удалось подключить папку. Попробуй ещё раз.':'Дождись завершения синхронизации или попробуй позже.');}
  }
  native.onCloudStatus(event=>{
    refreshCloud();
    if(event.changed && typeof sync==='function')sync();
  });

  async function exportFile() {
    try {
      const text=JSON.stringify({format:'ritm-backup',schema:1,exportedAt:new Date().toISOString(),habits:state.habits,logs:state.logs},null,2);
      const result=await send({command:'exportBackup',text,name:'ritm-'+today()+'.json'});
      if(result && !result.cancelled)note('Резервная копия сохранена');
    } catch { note('Не удалось сохранить копию'); }
  }
  async function importFile() {
    try {
      const result=await send({command:'importBackup'});
      if(result && !result.cancelled && typeof result.text==='string')await fileIn(new Blob([result.text],{type:'application/json'}));
    } catch { note('Не удалось прочитать копию'); }
  }
  function restoreArchived(id) {
    const habit=state.habits.find(h=>h.id===id);
    if(!habit?.archivedAt)return;
    if(habit.archivedAt>today()){
      act([{kind:'upsertHabit',habit:{...habit,archivedAt:null}}]);
      note('Привычка возвращается в план');return;
    }
    if(state.habits.length>=240){info('Предел привычек','В дневнике уже 240 записей, включая архив.');return;}
    openDialog(dh('Вернуть привычку?')+'<p class="lead">Прошлые отметки останутся в архиве. Будет создана новая активная привычка с теми же настройками.</p><div class="dialog-foot">'+btn('close','Отмена')+btn('winRestoreHabit','Вернуть','','btn primary','data-id="'+esc(id)+'"')+'</div>');
  }
  document.addEventListener('click',event=>{
    const b=event.target?.closest?.('[data-a]');
    if(!b)return;
    const action=b.dataset.a;
    const map={winCloudPick:'cloudPickFolder',winCloudConfirmPick:'cloudPickFolder',winCloudRetry:'cloudSync',winCloudDisconnect:'cloudDisconnect'};
    if(map[action]){
      event.preventDefault();event.stopImmediatePropagation();
      if(action==='winCloudPick' && cloud.connected){
        openDialog(dh('Сменить папку?')+'<p class="lead">Текущий дневник объединится с данными в новой папке. Файлы прежней папки Ритм не удалит.</p><div class="dialog-foot">'+btn('close','Отмена')+btn('winCloudConfirmPick','Выбрать папку','','btn primary')+'</div>');return;
      }
      if(action==='winCloudConfirmPick')closeDialog();
      cloudAction(map[action]);return;
    }
    if(action==='export'||action==='import'){
      event.preventDefault();event.stopImmediatePropagation();action==='export'?exportFile():importFile();return;
    }
    if(action==='archiveInfo'){
      event.preventDefault();event.stopImmediatePropagation();restoreArchived(b.dataset.id);return;
    }
    if(action==='winRestoreHabit'){
      event.preventDefault();event.stopImmediatePropagation();
      const h=state.habits.find(h=>h.id===b.dataset.id);
      if(h?.archivedAt && state.habits.length<240){
        closeDialog();
        act([{kind:'upsertHabit',habit:{...h,id:uid(),startDate:today(),archivedAt:null}}]);
        note('Привычка возвращается в план');
      }
    }
  },true);

  const labels={
    'Синхронизировано':'Сохранено на устройстве','Синхронизация':'Сохранение…','Проверка связи':'Открываем дневник',
    'Только на устройстве':'На этом устройстве','Не синхронизировано':'Не удалось сохранить',
    'Без сети · сохранено':'На этом устройстве','Требуется вход':'Дневник недоступен'
  };
  function decorate() {
    document.querySelectorAll('[data-status] .sync').forEach(el=>{
      for(const node of el.childNodes)if(node.nodeType===Node.TEXT_NODE && labels[node.textContent.trim()])node.textContent=labels[node.textContent.trim()];
    });
    const setup=[...document.querySelectorAll('section.panel h2')].find(el=>el.textContent.trim()==='Как установить');
    if(setup){
      const section=setup.closest('section');
      section.classList.add('native-cloud-panel');
      setup.textContent='iCloud Drive';
      section.querySelectorAll('.settingrow').forEach(row=>row.remove());
      const block=document.createElement('div');
      block.className='native-cloud-status';
      block.innerHTML='<p class="lead">Чтобы связать компьютеры и iPhone, включи iCloud Drive. На Windows требуется приложение «iCloud для Windows». На каждом устройстве выбери одну и ту же личную папку «Ритм». Текущий дневник объединится с её данными.</p><div class="provider-body"><strong class="provider-state"></strong><p class="small provider-detail"></p></div><div class="btnrow"><button type="button" class="btn primary" data-a="winCloudPick">Подключить iCloud Drive</button><button type="button" class="btn" data-a="winCloudRetry" hidden>Проверить</button><button type="button" class="btn" data-a="winCloudDisconnect" hidden>Отключить</button></div><p class="mini">Ритм проверяет папку автоматически при изменениях и пока приложение открыто. Локальная копия сохраняется без интернета. Передача между устройствами зависит от iCloud Drive. Не используй общую папку.</p>';
      section.appendChild(block);
      block.querySelector('.provider-body').style.cssText='margin:16px 0 0;padding:12px;border:1px solid var(--line);border-radius:13px;background:var(--soft)';
    }
    const panel=document.querySelector('.native-cloud-panel');
    if(panel){
      const change=(el,text)=>{if(el && el.textContent!==text)el.textContent=text};
      const label=cloud.syncing?'Обновляем папку…':!cloud.connected?'Не подключено':cloud.status==='permission'?'Папка недоступна':
        cloud.status==='error'?'Не удалось обновить папку':cloud.pending?'Ожидаем данные папки':
        cloud.peerSeen?'Получены данные другого устройства':'Папка обновлена';
      const detail=[];
      if(cloud.folder)detail.push('Папка: '+cloud.folder);
      if(cloud.lastSync && !Number.isNaN(+new Date(cloud.lastSync)))detail.push('Проверена: '+new Date(cloud.lastSync).toLocaleString('ru-RU',{dateStyle:'short',timeStyle:'short'}));
      if(cloud.error)detail.push(String(cloud.error));
      if(!cloud.connected)detail.push('Подключи папку на каждом устройстве.');
      change(panel.querySelector('.provider-state'),label);
      change(panel.querySelector('.provider-detail'),detail.join(' · '));
      const pick=panel.querySelector('[data-a=winCloudPick]'),retry=panel.querySelector('[data-a=winCloudRetry]'),off=panel.querySelector('[data-a=winCloudDisconnect]');
      change(pick,cloud.connected?'Выбрать папку':'Подключить iCloud Drive');
      if(pick)pick.disabled=!!cloud.syncing;
      for(const b of [retry,off])if(b){b.hidden=!cloud.connected;b.style.display=cloud.connected?'':'none';b.disabled=!!cloud.syncing;}
    }
    document.querySelectorAll('[data-a=archiveInfo]').forEach(b=>{
      if(b.textContent!=='Вернуть'){
        b.textContent='Вернуть'; b.className='inline-link restore'; b.setAttribute('aria-label','Вернуть привычку'); b.removeAttribute('title');
      }
    });
    const locked=document.querySelector('.workspace > .onboard h2');
    if(locked?.textContent==='Дневник закрыт'){
      locked.textContent='Дневник недоступен';
      const p=locked.closest('.onboard').querySelector('p');
      if(p)p.textContent='Не удалось открыть локальные данные. Проверь доступное место и попробуй снова.';
      locked.closest('.onboard').querySelector('[data-a=signin]')?.remove();
    }
    const loading=document.querySelector('.workspace>.onboard h2');
    if(loading?.textContent==='Открываем Ритм'){
      const p=loading.closest('.onboard').querySelector('p');
      if(p && p.textContent!=='Открываем сохранённый дневник…')p.textContent='Открываем сохранённый дневник…';
    }
  }
  const observer=new MutationObserver(decorate);
  observer.observe(document,{subtree:true,childList:true,characterData:true});
  document.addEventListener('DOMContentLoaded',()=>{document.documentElement.dataset.native='windows';decorate();refreshCloud();},{once:true});
})();
