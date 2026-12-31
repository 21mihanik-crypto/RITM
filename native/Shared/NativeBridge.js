/* This script is injected only into the main frame of the bundled native document. */
(() => {
  'use strict';
  const native = window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.ritmNative;
  if (!native || location.protocol !== 'ritm:' || location.hostname !== 'app') return;
  const send = body => native.postMessage(body);
  const initial = window.__RITM_NATIVE_STORAGE__ || {};
  delete window.__RITM_NATIVE_STORAGE__;
  const items = Object.assign(Object.create(null), initial);
  const storageKey = key => String(key).startsWith('ritm.');
  const storage = {
    get length() { return Object.keys(items).length; },
    key: index => Object.keys(items)[index] ?? null,
    getItem: key => Object.prototype.hasOwnProperty.call(items, String(key)) ? items[String(key)] : null,
    setItem(key, value) {
      key = String(key); value = String(value);
      if (!storageKey(key)) return;
      items[key] = value;
      send({ command: 'storageSet', key, value }).catch(() => {});
    },
    removeItem(key) {
      key = String(key);
      if (!storageKey(key)) return;
      delete items[key];
      send({ command: 'storageRemove', key }).catch(() => {});
    },
    clear() {
      for (const key of Object.keys(items)) this.removeItem(key);
    }
  };
  window.__RITM_NATIVE_STORE__ = storage;
  // Custom WebKit URL schemes do not guarantee persistent DOM storage on every OS version.
  // Keep app-scoped data in a native mirror, including an offline queue and appearance.
  try { Object.defineProperty(window, 'localStorage', { get: () => storage, configurable: true }); }
  catch (_) {
    try {
      window.localStorage.getItem = storage.getItem;
      window.localStorage.setItem = storage.setItem;
      window.localStorage.removeItem = storage.removeItem;
    } catch (_) {}
  }

  // The journal is local. No Wi-Fi connection or service-worker registration is required.
  try { Object.defineProperty(navigator, 'onLine', { get: () => true, configurable: true }); }
  catch (_) {
    try { Object.defineProperty(Navigator.prototype, 'onLine', { get: () => true }); } catch (_) {}
  }
  window.addEventListener('offline', event => event.stopImmediatePropagation(), true);
  window.addEventListener('online', event => event.stopImmediatePropagation(), true);
  const originalFetch = window.fetch.bind(window);
  window.fetch = async (resource, init = {}) => {
    const raw = typeof resource === 'string' || resource instanceof URL ? resource : resource.url;
    const url = new URL(raw, location.href);
    if (url.protocol === 'ritm:' && url.hostname === 'app' && /^(\/api\/state|\/api\/ops)$/.test(url.pathname)) {
      if (init.signal?.aborted) throw new DOMException('Запрос отменён', 'AbortError');
      const method = init.method || (resource && resource.method) || 'GET';
      const packet = await send({
        command: 'api', path: url.pathname, method: String(method).toUpperCase(),
        ...(typeof init.body === 'string' ? { body: init.body } : {})
      });
      return new Response(packet.body, {
        status: packet.status,
        headers: { 'Content-Type': 'application/json; charset=utf-8', 'Cache-Control': 'no-store' }
      });
    }
    if (url.protocol === 'blob:' || (url.protocol === 'ritm:' && url.hostname === 'app')) return originalFetch(resource, init);
    throw new TypeError('Встроенный дневник не подключается к сторонним сайтам.');
  };
  // The original web bundle checks and registers a PWA worker. Native builds already
  // contain the complete offline shell, so provide a harmless fulfilled registration.
  const noopWorker = { register: () => Promise.resolve({}) };
  try { Object.defineProperty(navigator, 'serviceWorker', { get: () => noopWorker, configurable: true }); }
  catch (_) {
    try {
      const proto = Object.getPrototypeOf(navigator);
      if (Object.getOwnPropertyDescriptor(proto, 'serviceWorker')?.configurable) delete proto.serviceWorker;
    } catch (_) {}
  }


  // Some WebKit versions give custom scheme documents opaque origins and can reject even
  // same-document history updates. The selected tab remains in the UI if that happens.
  window.__RITM_REPLACE_HISTORY__ = (...args) => {
    try { return history.replaceState(...args); }
    catch (error) {
      if (typeof args[2] === 'string' && args[2].startsWith('#')) return;
      throw error;
    }
  };

  const notice = (message) => {
    if (typeof toast === 'function') toast(message);
  };
  const exportFile = async () => {
    try {
      const backup = JSON.stringify({
        format: 'ritm-backup', schema: 1, exportedAt: new Date().toISOString(),
        habits: state.habits, logs: state.logs
      }, null, 2);
      const result = await send({
        command: 'exportBackup', text: backup, name: 'ritm-' + today() + '.json'
      });
      if (result && !result.cancelled) notice('Резервная копия сохранена');
    } catch (_) { notice('Не удалось сохранить копию'); }
  };
  const importFile = async () => {
    try {
      const result = await send({ command: 'importBackup' });
      if (result && !result.cancelled && typeof result.text === 'string') {
        await fileIn(new Blob([result.text], { type: 'application/json' }));
      }
    } catch (_) { notice('Не удалось прочитать копию'); }
  };
  let cloud = { connected: false, syncing: false, pending: false, status: 'disconnected' };
  async function refreshCloud() {
    try {
      const next = await send({ command: 'cloudStatus' });
      if (next && typeof next.connected === 'boolean') cloud = next;
      decorate();
    } catch (_) {}
  }
  async function cloudCommand(command) {
    try {
      const next = await send({ command });
      if (next && typeof next.connected === 'boolean') cloud = next;
      decorate();
    } catch (error) {
      notice(command === 'cloudPickFolder' ? 'Не удалось подключить папку. Попробуй ещё раз.' : 'Дождись завершения синхронизации или попробуй позже.');
    }
  }
  window.addEventListener('ritmcloudstatus', event => {
    refreshCloud();
    if (event.detail?.changed && typeof sync === 'function') sync();
  });

  document.addEventListener('click', event => {
    const button = event.target.closest?.('[data-a]');
    if (!button) return;
    const cloudActions = { nativeCloudPick: 'cloudPickFolder', nativeCloudConfirmPick: 'cloudPickFolder', nativeCloudRetry: 'cloudSync', nativeCloudDisconnect: 'cloudDisconnect' };
    if (cloudActions[button.dataset.a]) {
      event.preventDefault(); event.stopImmediatePropagation();
      if (button.dataset.a === 'nativeCloudPick' && cloud.connected && typeof openDialog === 'function') {
        openDialog(dh('Сменить папку?') + '<p class="lead">Ритм объединит текущий локальный дневник с данными в новой выбранной папке. Файлы в прежней папке Ритм не удалит.</p><div class="dialog-foot">' + btn('close', 'Отмена') + btn('nativeCloudConfirmPick', 'Выбрать папку', '', 'btn primary') + '</div>');
        return;
      }
      if (button.dataset.a === 'nativeCloudConfirmPick' && typeof closeDialog === 'function') closeDialog();
      cloudCommand(cloudActions[button.dataset.a]);
      return;
    }
    if (button.dataset.a === 'export' || button.dataset.a === 'import') {
      event.preventDefault(); event.stopImmediatePropagation();
      button.dataset.a === 'export' ? exportFile() : importFile();
    }
  }, true);

  const nativeStatus = {
    'Синхронизировано': 'Сохранено на устройстве',
    'Синхронизация': 'Сохранение…',
    'Проверка связи': 'Открываем дневник',
    'Только на устройстве': 'На этом устройстве',
    'Не синхронизировано': 'Не удалось сохранить',
    'Без сети · сохранено': 'На этом устройстве',
    'Требуется вход': 'Дневник недоступен'
  };
  function decorate() {
    document.querySelectorAll('[data-status] .sync').forEach(el => {
      for (const node of el.childNodes) {
        if (node.nodeType === Node.TEXT_NODE && nativeStatus[node.textContent.trim()]) {
          node.textContent = nativeStatus[node.textContent.trim()];
        }
      }
    });
    const setup = [...document.querySelectorAll('section.panel h2')].find(el => el.textContent.trim() === 'Как установить');
    if (setup) {
      const section = setup.closest('section');
      section.classList.add('native-cloud-panel');
      setup.textContent = 'iCloud Drive';
      section.querySelectorAll('.settingrow').forEach(row => row.remove());
      const block = document.createElement('div');
      block.className = 'native-cloud-status';
      block.innerHTML = '<p class="lead">На Mac и iPhone выбери одну и ту же личную папку «Ритм» в iCloud Drive. Не используй папку, которой поделился с другими. Текущий дневник объединится с данными в этой папке. После подключения Ритм автоматически проверяет её при изменениях и пока приложение открыто.</p><div class="provider-body"><strong class="provider-state"></strong><p class="small provider-detail"></p></div><div class="btnrow"><button type="button" class="btn primary" data-a="nativeCloudPick">Подключить iCloud Drive</button><button type="button" class="btn" data-a="nativeCloudRetry" hidden>Проверить</button><button type="button" class="btn" data-a="nativeCloudDisconnect" hidden>Отключить</button></div><p class="mini">Локальная копия сохраняется даже без интернета. Передача между устройствами зависит от iCloud Drive; изменения не обязательно появляются сразу.</p>';
      section.appendChild(block);
      block.querySelector('.provider-body').style.cssText = 'margin:16px 0 0;padding:12px;border:1px solid var(--line);border-radius:13px;background:var(--soft)';
    }
    const panel = document.querySelector('.native-cloud-panel');
    if (panel) {
      const changeText = (el, text) => { if (el && el.textContent !== text) el.textContent = text; };
      const label = cloud.syncing ? 'Обновляем папку…' :
        !cloud.connected ? 'Не подключено' :
        cloud.status === 'permission' ? 'Папка недоступна' :
        cloud.status === 'error' ? 'Не удалось обновить папку' :
        cloud.pending || cloud.status === 'pending' ? 'Ожидаем данные папки' :
        cloud.peerSeen ? 'Получены данные другого устройства' : 'Папка обновлена';
      const info = [];
      if (cloud.folder) info.push('Папка: ' + cloud.folder);
      if (cloud.lastSync && !Number.isNaN(+new Date(cloud.lastSync))) {
        info.push('Проверена: ' + new Date(cloud.lastSync).toLocaleString('ru-RU', { dateStyle: 'short', timeStyle: 'short' }));
      }
      if (cloud.status === 'permission') info.push('Выбери ту же папку заново.');
      else if (cloud.status === 'error') info.push('Локальный дневник продолжает работать.');
      else if (!cloud.connected) info.push('Подключи папку на каждом устройстве.');
      changeText(panel.querySelector('.provider-state'), label);
      changeText(panel.querySelector('.provider-detail'), info.join(' · '));
      const pick = panel.querySelector('[data-a=nativeCloudPick]'), retry = panel.querySelector('[data-a=nativeCloudRetry]'), disconnect = panel.querySelector('[data-a=nativeCloudDisconnect]');
      changeText(pick, cloud.connected ? 'Выбрать папку' : 'Подключить iCloud Drive');
      if (pick) pick.disabled = !!cloud.syncing;
      if (retry) { retry.hidden = !cloud.connected; retry.style.display = cloud.connected ? '' : 'none'; retry.disabled = !!cloud.syncing; }
      if (disconnect) { disconnect.hidden = !cloud.connected; disconnect.style.display = cloud.connected ? '' : 'none'; disconnect.disabled = !!cloud.syncing; }
    }
    const lockedTitle = document.querySelector('.workspace > .onboard h2');
    if (lockedTitle?.textContent === 'Дневник закрыт') {
      lockedTitle.textContent = 'Дневник недоступен';
      const panel = lockedTitle.closest('.onboard'), p = panel.querySelector('p');
      if (p) p.textContent = 'Не удалось открыть локальные данные. Проверь доступное место и попробуй снова.';
      panel.querySelector('[data-a=signin]')?.remove();
    }
    const boot = document.querySelector('.workspace > .onboard h2');
    if (boot?.textContent === 'Открываем Ритм') {
      const p = boot.closest('.onboard').querySelector('p');
      if (p?.textContent !== 'Открываем сохранённый дневник…') p.textContent = 'Открываем сохранённый дневник…';
    }
  }
  const observer = new MutationObserver(decorate);
  observer.observe(document, { subtree: true, childList: true, characterData: true });
  document.addEventListener('DOMContentLoaded', () => {
    document.documentElement.dataset.native = 'true';
    decorate();
    refreshCloud();
  }, { once: true });
})();
