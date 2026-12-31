'use strict';
const { contextBridge, ipcRenderer } = require('electron');
const allowed = new Set(['api','importBackup','exportBackup','cloudStatus','cloudPickFolder','cloudSync','cloudDisconnect']);
// The isolated sandboxed renderer receives only this narrow request surface. Raw ipcRenderer
// and event objects are deliberately never exposed to any page script.
contextBridge.exposeInMainWorld('ritmWindows', Object.freeze({
  request: (payload) => {
    if (!payload || typeof payload !== 'object' || !allowed.has(payload.command))
      return Promise.reject(new Error('Недопустимая команда.'));
    return ipcRenderer.invoke('ritm:request',payload);
  },
  onCloudStatus: callback => {
    if(typeof callback !== 'function')return;
    ipcRenderer.on('ritm:cloud-status',(_event,detail)=>callback({changed:!!detail?.changed}));
  }
}));
