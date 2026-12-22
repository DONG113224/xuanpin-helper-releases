'use strict';
// 真機實測用：程式在雲端電腦開起來之後，用 Electron 的偵錯口（--remote-debugging-port）看它的畫面有沒有正常。
// 只連「我們自己剛開的這個程式」的本機偵錯口；不連任何網站、不碰 Chrome。
// 用法：node scripts/real-run-probe.cjs --port 9333 --out 資料夾 [--pid 程式代號] [--wait 秒]
// 產出：資料夾裡的 probe.json（細節）、verdict.json（及不及格）、每個畫面一張 png。及格結束代碼 0，不及格 1。
const fs = require('node:fs');
const path = require('node:path');

const NOISE = /ERR_INTERNET_DISCONNECTED|ERR_NAME_NOT_RESOLVED|ERR_CONNECTION|ERR_NETWORK|ERR_BLOCKED|Failed to load resource/i;
const MIN_TEXT = 20;

// 把探測到的資料判成及格或不及格（純函式，tests/real-run.test.cjs 會測）
function judge(report) {
  const problems = [];
  if (report.processAlive === false) problems.push('程式沒有活著（開起來之後就結束了）');
  const targets = report.targets || [];
  const shell = targets.find((t) => t.role === 'shell');
  const health = targets.find((t) => t.role === 'health');
  if (!shell) problems.push('找不到主視窗（選品小幫手的主畫面沒出來）');
  if (!health) problems.push('找不到健檢頁（選品健檢的畫面沒出來）');
  for (const t of [shell, health].filter(Boolean)) {
    const name = t.role === 'shell' ? '主視窗' : '健檢頁';
    if (t.readyState !== 'complete') problems.push(`${name}還在載入或卡住（readyState=${t.readyState}）`);
    if (!(t.bodyTextLength >= MIN_TEXT)) problems.push(`${name}是白畫面或幾乎沒有字（${t.bodyTextLength} 字）`);
    const bad = (t.errors || []).filter((e) => !NOISE.test(e));
    if (bad.length) problems.push(`${name}有程式錯誤：${bad.slice(0, 3).join('；')}`);
  }
  if (shell && shell.hasDesktopApi !== true) problems.push('主視窗沒有拿到 window.desktop（preload 橋接沒接上）');
  if (health && health.healthScriptRan !== true) problems.push('健檢頁的內嵌程式沒有跑起來（打亂或安全雜湊弄壞的典型症狀）');
  return { ok: problems.length === 0, problems };
}

const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
const roleOf = (url) => (/xuanpin-check\.html/.test(url) ? 'health' : /\/ui\/index\.html/.test(url) ? 'shell' : 'other');

function openCdp(wsUrl) {
  return new Promise((resolve, reject) => {
    const ws = new WebSocket(wsUrl); let id = 0; const pending = new Map(); const listeners = [];
    ws.addEventListener('message', (e) => {
      const m = JSON.parse(String(e.data));
      if (m.id && pending.has(m.id)) { const { res, rej } = pending.get(m.id); pending.delete(m.id); m.error ? rej(new Error(m.error.message)) : res(m.result); }
      else if (m.method) for (const l of listeners) l(m);
    });
    ws.addEventListener('error', () => reject(new Error('連不上偵錯口')));
    ws.addEventListener('open', () => resolve({
      send: (method, params = {}) => new Promise((res, rej) => { const i = ++id; pending.set(i, { res, rej }); ws.send(JSON.stringify({ id: i, method, params })); setTimeout(() => { if (pending.delete(i)) rej(new Error('逾時：' + method)); }, 20000); }),
      on: (l) => listeners.push(l), close: () => { try { ws.close(); } catch {} }
    }));
  });
}

async function listPages(port) {
  try { const r = await fetch(`http://127.0.0.1:${port}/json/list`); return (await r.json()).filter((t) => t.type === 'page'); } catch { return []; }
}

async function inspect(port, target, outDir, stamp) {
  const cdp = await openCdp(target.webSocketDebuggerUrl);
  const errors = [];
  cdp.on((m) => {
    if (m.method === 'Runtime.exceptionThrown') errors.push('exception: ' + (m.params.exceptionDetails?.exception?.description || m.params.exceptionDetails?.text || '').split('\n')[0]);
    else if (m.method === 'Runtime.consoleAPICalled' && m.params.type === 'error') errors.push('console.error: ' + (m.params.args || []).map((a) => a.value ?? a.description ?? '').join(' ').slice(0, 300));
    else if (m.method === 'Log.entryAdded' && m.params.entry.level === 'error') errors.push('log.error: ' + String(m.params.entry.text).slice(0, 300));
  });
  await cdp.send('Runtime.enable'); await cdp.send('Log.enable'); await cdp.send('Page.enable');
  await sleep(3000); // 讓載入時的錯誤補送過來
  const role = roleOf(target.url);
  const value = async (expression) => (await cdp.send('Runtime.evaluate', { expression, returnByValue: true })).result?.value;
  const base = JSON.parse(await value(`JSON.stringify({ readyState: document.readyState, title: document.title,
    text: (document.body ? document.body.innerText : '').trim().slice(0, 600),
    bodyTextLength: (document.body ? document.body.innerText : '').trim().length,
    hasDesktopApi: typeof window.desktop === 'object' && window.desktop !== null,
    xpExt: document.documentElement.getAttribute('data-xp-ext'),
    xponVisible: !!document.getElementById('xpon') && !document.getElementById('xpon').hidden,
    hasRun: !!document.getElementById('run') })`));
  const item = { role, url: target.url, ...base, healthScriptRan: role === 'health' ? (base.xponVisible && !!base.xpExt) : undefined, errors };
  if (role === 'shell' && base.hasDesktopApi) {
    try { // 只讀狀態：跟 startup-local 測試同一個呼叫，不連網站
      const r = await cdp.send('Runtime.evaluate', { awaitPromise: true, returnByValue: true, expression: "Promise.resolve(window.desktop.state('new')).then(function (s) { return JSON.stringify({ pages: s.pages, browserMode: s.browserMode, chrome: s.chrome && Object.keys(s.chrome), update: s.update && s.update.message }); })" });
      const s = JSON.parse(r.result.value);
      item.state = s;
    } catch (e) { item.stateError = String(e.message || e); }
    // 公開倉庫版：紀錄是公開的，設定頁的配對資訊與登入訊息只記字數、不記內容
    item.settingsTextLength = await value(`((document.getElementById('chrome-pair-info') || {}).textContent || '').length`);
    item.accessMessageLength = await value(`((document.getElementById('access-message') || {}).textContent || '').length`);
  }
  try {
    const shot = await cdp.send('Page.captureScreenshot', { format: 'png' });
    item.screenshot = `${stamp}-${role}.png`; fs.writeFileSync(path.join(outDir, item.screenshot), Buffer.from(shot.data, 'base64'));
  } catch (e) { item.screenshotError = String(e.message || e); }
  cdp.close();
  return item;
}

async function main() {
  const arg = (n, d) => { const i = process.argv.indexOf('--' + n); return i > 0 ? process.argv[i + 1] : d; };
  const port = Number(arg('port', 9333)), out = path.resolve(arg('out', 'probe-out')), wait = Number(arg('wait', 120)) * 1000, pid = arg('pid'), stamp = arg('stamp', 'run');
  fs.mkdirSync(out, { recursive: true });
  const started = Date.now(); let pages = [];
  while (Date.now() - started < wait) {
    pages = await listPages(port);
    if (pages.some((p) => roleOf(p.url) === 'shell') && pages.some((p) => roleOf(p.url) === 'health')) break;
    await sleep(1000);
  }
  await sleep(2000);
  pages = await listPages(port);
  const targets = [];
  for (const p of pages) { try { targets.push(await inspect(port, p, out, stamp)); } catch (e) { targets.push({ role: roleOf(p.url), url: p.url, errors: ['探測失敗：' + e.message], bodyTextLength: 0 }); } }
  let processAlive = true;
  if (pid) { try { process.kill(Number(pid), 0); } catch { processAlive = false; } }
  const report = { at: new Date().toISOString(), port, waitedMs: Date.now() - started, processAlive, targets: targets.map((t) => ({ ...t })), state: targets.find((t) => t.role === 'shell')?.state };
  const verdict = judge(report);
  fs.writeFileSync(path.join(out, `${stamp}-probe.json`), JSON.stringify(report, null, 2));
  fs.writeFileSync(path.join(out, `${stamp}-verdict.json`), JSON.stringify(verdict, null, 2));
  console.log(verdict.ok ? '真機探測及格' : '真機探測不及格：\n- ' + verdict.problems.join('\n- '));
  for (const t of targets) console.log(`  [${t.role}] ${t.url} readyState=${t.readyState} 字數=${t.bodyTextLength} 錯誤=${(t.errors || []).length}`);
  process.exit(verdict.ok ? 0 : 1);
}

module.exports = { judge, roleOf };
if (require.main === module) main().catch((e) => { console.error('探測程式本身出錯：' + (e.stack || e)); process.exit(2); });
