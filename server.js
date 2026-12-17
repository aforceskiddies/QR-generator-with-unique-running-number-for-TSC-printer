// Serves index.html and hands out per-input unique IDs. No dependencies.
// Counters live in counters.json. Node is single-threaded and the update below is
// synchronous, so two simultaneous requests can never receive the same number.
const http = require('http');
const fs = require('fs');
const path = require('path');

const PORT = process.env.PORT || 8765;
const FILE = process.env.COUNTERS || path.join(__dirname, 'counters.json');
const PAD = 3;
const MAX_ID = 10 ** PAD - 1; // 999: the ID would no longer fit its fixed width

const counters = fs.existsSync(FILE) ? JSON.parse(fs.readFileSync(FILE, 'utf8')) : {};

const MAX_QTY = 100;

function next(input, qty) {
  const prev = counters[input] || 0;
  if (prev + qty > MAX_ID) {
    const e = new Error(`Only ${Math.max(MAX_ID - prev, 0)} IDs left for ${input} (max ${MAX_ID}). Reset its counter in counters.json.`);
    e.status = 409;
    throw e;
  }
  counters[input] = prev + qty;
  try {
    fs.writeFileSync(FILE, JSON.stringify(counters));
  } catch (e) {
    counters[input] = prev; // never issue an ID that wasn't saved
    throw e;
  }
  return Array.from({ length: qty }, (_, k) => `${input}-${String(prev + 1 + k).padStart(PAD, '0')}`);
}

http.createServer((req, res) => {
  if (req.method === 'POST' && req.url === '/api/next') {
    let body = '';
    req.on('data', c => { body += c; if (body.length > 1024) req.destroy(); });
    req.on('end', () => {
      let input, qty;
      try { const j = JSON.parse(body); input = String(j.input || '').trim(); qty = j.qty === undefined ? 1 : j.qty; } catch {}
      if (!/^[A-Za-z0-9-]{1,32}$/.test(input) || !Number.isInteger(qty) || qty < 1 || qty > MAX_QTY) {
        res.writeHead(400, { 'content-type': 'application/json' });
        return res.end(JSON.stringify({ error: `Input must be 1-32 letters, digits or "-"; qty 1-${MAX_QTY}.` }));
      }
      try {
        const ids = next(input, qty);
        res.writeHead(200, { 'content-type': 'application/json' });
        res.end(JSON.stringify({ ids }));
      } catch (e) {
        if (!e.status) console.error(e);
        res.writeHead(e.status || 500, { 'content-type': 'application/json' });
        res.end(JSON.stringify({ error: e.status ? e.message : 'Server could not save the counter.' }));
      }
    });
  } else if (req.method === 'GET' && req.url === '/download/helper') {
    // The page's own address is baked in as the only origin the helper will accept.
    const host = req.headers.host || '';
    if (!/^[A-Za-z0-9.\-]+(:\d+)?$/.test(host)) { res.writeHead(400).end(); return; }
    const proto = process.env.PUBLIC_ORIGIN ? '' : (req.headers['x-forwarded-proto'] === 'https' || req.socket.encrypted ? 'https' : 'http');
    const origin = process.env.PUBLIC_ORIGIN || `${proto}://${host}`;
    const bat = fs.readFileSync(path.join(__dirname, 'helper', 'TDC-Print-Helper.template.bat'), 'utf8')
      .replace(/\r?\n/g, '\r\n').replace('__ORIGINS__', origin);
    res.writeHead(200, {
      'content-type': 'application/octet-stream',
      'content-disposition': 'attachment; filename="TDC-Print-Helper.bat"',
      'cache-control': 'no-store',
    });
    res.end(bat);
  } else if (req.method === 'GET' && (req.url === '/assets/helper-off.jpg' || req.url === '/assets/helper-on.jpg')) {
    res.writeHead(200, { 'content-type': 'image/jpeg', 'cache-control': 'public, max-age=3600' });
    fs.createReadStream(path.join(__dirname, req.url)).pipe(res);
  } else if (req.method === 'GET' && req.url === '/vendor/qrcode.js') {
    res.writeHead(200, { 'content-type': 'text/javascript' });
    fs.createReadStream(path.join(__dirname, 'vendor', 'qrcode.js')).pipe(res);
  } else if (req.method === 'GET' && (req.url === '/' || req.url === '/index.html')) {
    res.writeHead(200, { 'content-type': 'text/html; charset=utf-8' });
    fs.createReadStream(path.join(__dirname, 'index.html')).pipe(res);
  } else {
    res.writeHead(404).end();
  }
}).listen(PORT, () => console.log(`http://localhost:${PORT}`));
