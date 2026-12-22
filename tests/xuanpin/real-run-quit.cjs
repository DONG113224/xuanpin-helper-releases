'use strict';
// 真機實測「結束程式」用的小工具（只在雲端電腦跑，不碰任何真的 Chrome、不連蝦皮／1688）。
//   hang-server <port>        假裝是「Chrome 跳了允許、但沒人按」：接受連線但永遠不回應（小幫手會一直等）
//   feed-server <dir> <port> [卡住秒數]  本機更新來源：把資料夾裡的 latest.yml＋安裝檔當成更新伺服器；
//                            給了卡住秒數就模擬「網路卡住」：開頭那幾秒收到的請求一律收下、永遠不回（之後的請求正常回）
//   main-quit <inspectPort>   用程式主行程的偵錯口呼叫 app.quit()（跟按系統匣／選單「結束」同一個呼叫）
const net = require('node:net');
const http = require('node:http');
const fs = require('node:fs');
const path = require('node:path');

const [cmd, a, b] = process.argv.slice(2);
if (cmd === 'hang-server') {
  const keep = [];
  net.createServer(sock => { keep.push(sock); sock.on('error', () => {}); }).listen(Number(a), '127.0.0.1', () => console.log('hang-server 在 ' + a));
} else if (cmd === 'feed-server') {
  const root = path.resolve(a), hangMs = Number(process.argv[5] || 0) * 1000, born = Date.now(), held = [];
  http.createServer((req, res) => {
    if (Date.now() - born < hangMs) { console.log('feed 卡住不回 ' + req.method + ' ' + req.url); held.push(res); return; }
    const file = path.join(root, decodeURIComponent(new URL(req.url, 'http://x').pathname).replace(/^\/+/, ''));
    if (!file.startsWith(root) || !fs.existsSync(file) || fs.statSync(file).isDirectory()) { res.writeHead(404); res.end(); return; }
    console.log('feed ' + req.method + ' ' + req.url);
    res.writeHead(200, { 'Content-Length': fs.statSync(file).size }); fs.createReadStream(file).pipe(res);
  }).listen(Number(b), '127.0.0.1', () => console.log('feed-server 在 ' + b + '：' + root));
} else if (cmd === 'main-quit') {
  (async () => {
    let list;
    for (let i = 0; i < 30 && !list?.length; i++) { try { list = await (await fetch(`http://127.0.0.1:${a}/json/list`)).json(); } catch {} if (!list?.length) await new Promise(r => setTimeout(r, 1000)); }
    if (!list?.length) { console.log('找不到主行程偵錯口'); process.exit(2); }
    const ws = new WebSocket(list[0].webSocketDebuggerUrl);
    await new Promise((res, rej) => { ws.onopen = res; ws.onerror = () => rej(new Error('連不上主行程')); });
    let id = 0; const send = (method, params) => new Promise(res => { const i = ++id; ws.addEventListener('message', function h(e) { const m = JSON.parse(e.data); if (m.id === i) { ws.removeEventListener('message', h); res(m); } }); ws.send(JSON.stringify({ id: i, method, params })); });
    const r = await send('Runtime.evaluate', { expression: "require('electron').app.quit(), 'quit-called'", includeCommandLineAPI: true });
    console.log('呼叫 app.quit()：' + JSON.stringify(r.result?.result?.value ?? r.result?.exceptionDetails?.text ?? r.error));
    try { ws.close(); } catch {}
    process.exit(0);
  })().catch(e => { console.log('main-quit 失敗：' + e.message); process.exit(2); });
} else { console.log('用法見檔頭'); process.exit(1); }
