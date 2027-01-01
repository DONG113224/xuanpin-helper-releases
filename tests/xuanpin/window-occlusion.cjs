'use strict';
// 量 Windows 上兩個 Chrome 視窗互相蓋住時，網頁看不看得到。只用暫時資料夾和 about:blank，不連任何網站。
const cp = require('node:child_process'), fs = require('node:fs'), os = require('node:os'), path = require('node:path');
const exe = ['C:\\Program Files\\Google\\Chrome\\Application\\chrome.exe', 'C:\\Program Files (x86)\\Google\\Chrome\\Application\\chrome.exe'].find(p => fs.existsSync(p));
const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'xp-win-')), wait = ms => new Promise(r => setTimeout(r, ms));
(async () => {
  const chrome = cp.spawn(exe, ['--user-data-dir=' + dir, '--remote-debugging-port=0', '--no-first-run', '--no-default-browser-check', '--start-maximized', 'about:blank'], { stdio: 'ignore' });
  let port; for (let i = 0; i < 100 && !port; i++) { await wait(200); try { port = fs.readFileSync(path.join(dir, 'DevToolsActivePort'), 'utf8').split('\n'); } catch {} }
  const ws = new WebSocket(`ws://127.0.0.1:${port[0]}${port[1]}`), jobs = new Map(); let n = 0; await new Promise(r => { ws.onopen = r; });
  ws.onmessage = e => { const m = JSON.parse(e.data); if (!m.id) return; const j = jobs.get(m.id); jobs.delete(m.id); m.error ? j[1](Error(m.error.message)) : j[0](m.result); };
  const send = (method, params = {}, sessionId) => new Promise((ok, no) => { const id = ++n; jobs.set(id, [ok, no]); ws.send(JSON.stringify({ id, method, params, sessionId })); });
  const open = async newWindow => { const { targetId } = await send('Target.createTarget', { url: 'about:blank', newWindow }); const { sessionId } = await send('Target.attachToTarget', { targetId, flatten: true }); return { targetId, sessionId, ...(await send('Browser.getWindowForTarget', { targetId })) }; };
  const see = async (name, tabs) => { await wait(4000); const r = []; for (const t of tabs) { const v = await send('Runtime.evaluate', { expression: 'document.visibilityState', returnByValue: true }, t.sessionId); const w = await send('Browser.getWindowForTarget', { targetId: t.targetId }); r.push(v.result.value + ' ' + w.bounds.windowState + ' ' + w.bounds.width + 'x' + w.bounds.height); } console.log(name + '： A=' + r[0] + (r[1] ? ' ｜ B=' + r[1] : '')); };
  const front = t => send('Target.activateTarget', { targetId: t.targetId });
  const A = await open(false); await front(A); await see('只有 A', [A]);
  const B = await open(true); await front(B); await see('開 B（Chrome 自己決定大小）', [A, B]);
  await front(A); await see('把 A 叫到前面', [A, B]); await front(B); await see('再把 B 叫到前面', [A, B]);
  const b = (await send('Browser.getWindowForTarget', { targetId: B.targetId })).bounds;
  if (b.windowState !== 'normal') await send('Browser.setWindowBounds', { windowId: B.windowId, bounds: { windowState: 'normal' } });
  await send('Browser.setWindowBounds', { windowId: B.windowId, bounds: { left: 60, top: 60, width: Math.max(500, b.width - 160), height: Math.max(400, b.height - 160) } });
  await front(B); await see('B 縮小並在前面', [A, B]); await front(A); await see('A 蓋住縮小的 B', [A, B]); await front(B); await see('B 再叫回來', [A, B]);
  ws.close(); chrome.kill(); process.exit(0);
})().catch(e => { console.log('失敗', e.message); process.exit(1); });
