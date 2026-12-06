'use strict';
/*
 * Volume Panel - Stream Dock plugin
 * Replicates PC Panel style behaviour: focused-app volume, per-app volume,
 * master volume, plus configurable press actions.
 * No npm dependencies: includes a tiny WebSocket client and talks to a
 * PowerShell audio helper over stdin/stdout.
 */
const net = require('net');
const crypto = require('crypto');
const fs = require('fs');
const path = require('path');
const { spawn } = require('child_process');
const { EventEmitter } = require('events');

const os = require('os');
const ROOT = path.join(__dirname, '..');
// Log somewhere writable (the plugin folder under Program Files is usually read-only).
const LOG_DIR = path.join(process.env.LOCALAPPDATA || os.tmpdir(), 'VolumePanel');
try { fs.mkdirSync(LOG_DIR, { recursive: true }); } catch (e) { /* ignore */ }
const LOG_FILE = path.join(LOG_DIR, 'volumepanel.log');

try {
  if (fs.existsSync(LOG_FILE) && fs.statSync(LOG_FILE).size > 200 * 1024) fs.writeFileSync(LOG_FILE, '');
} catch (e) { /* ignore */ }
// First line proves the plugin actually started.
try { fs.appendFileSync(LOG_FILE, new Date().toISOString() + ' plugin process started (v1.6.1)\n'); } catch (e) { /* ignore */ }

function log() {
  try {
    const parts = Array.prototype.slice.call(arguments).map(function (x) {
      return typeof x === 'string' ? x : (x && x.stack) || JSON.stringify(x);
    });
    fs.appendFileSync(LOG_FILE, new Date().toISOString() + ' ' + parts.join(' ') + '\n');
  } catch (e) { /* ignore */ }
}

process.on('uncaughtException', function (e) { log('uncaughtException', e); });
process.on('unhandledRejection', function (e) { log('unhandledRejection', e); });

// ---------------------------------------------------------------- WebSocket
class WS extends EventEmitter {
  constructor(host, port) {
    super();
    this.buf = Buffer.alloc(0);
    this.handshaken = false;
    this.frag = [];
    this.fragOp = 0;
    const key = crypto.randomBytes(16).toString('base64');
    this.sock = net.connect(port, host);
    this.sock.setNoDelay(true);
    this.sock.on('connect', () => {
      this.sock.write(
        'GET / HTTP/1.1\r\nHost: ' + host + ':' + port + '\r\nUpgrade: websocket\r\n' +
        'Connection: Upgrade\r\nSec-WebSocket-Key: ' + key + '\r\nSec-WebSocket-Version: 13\r\n\r\n');
    });
    this.sock.on('data', (d) => this._data(d));
    this.sock.on('close', () => this.emit('close'));
    this.sock.on('error', (e) => this.emit('error', e));
  }
  _data(d) {
    this.buf = Buffer.concat([this.buf, d]);
    if (!this.handshaken) {
      const i = this.buf.indexOf('\r\n\r\n');
      if (i < 0) return;
      const head = this.buf.slice(0, i).toString('latin1');
      if (!/^HTTP\/1\.1 101/.test(head)) {
        this.emit('error', new Error('WebSocket handshake failed: ' + head.split('\r\n')[0]));
        this.sock.destroy();
        return;
      }
      this.buf = this.buf.slice(i + 4);
      this.handshaken = true;
      this.emit('open');
    }
    this._frames();
  }
  _frames() {
    for (;;) {
      const b = this.buf;
      if (b.length < 2) return;
      const fin = !!(b[0] & 0x80);
      const op = b[0] & 0x0f;
      const masked = !!(b[1] & 0x80);
      let len = b[1] & 0x7f;
      let off = 2;
      if (len === 126) {
        if (b.length < 4) return;
        len = b.readUInt16BE(2); off = 4;
      } else if (len === 127) {
        if (b.length < 10) return;
        len = Number(b.readBigUInt64BE(2)); off = 10;
      }
      let mask = null;
      if (masked) {
        if (b.length < off + 4) return;
        mask = b.slice(off, off + 4); off += 4;
      }
      if (b.length < off + len) return;
      const p = Buffer.from(b.slice(off, off + len));
      if (mask) for (let i = 0; i < p.length; i++) p[i] ^= mask[i & 3];
      this.buf = b.slice(off + len);
      this._frame(fin, op, p);
    }
  }
  _frame(fin, op, p) {
    if (op === 0x8) { this.sock.end(); return; }
    if (op === 0x9) { this._send(0xA, p); return; }
    if (op === 0xA) return;
    if (op === 0x1 || op === 0x2) { this.fragOp = op; this.frag = [p]; }
    else if (op === 0x0) { this.frag.push(p); }
    if (fin) {
      const full = Buffer.concat(this.frag);
      this.frag = [];
      if (this.fragOp === 0x1) this.emit('message', full.toString('utf8'));
    }
  }
  _send(op, payload) {
    const len = payload.length;
    let head;
    if (len < 126) { head = Buffer.alloc(2); head[1] = 0x80 | len; }
    else if (len < 65536) { head = Buffer.alloc(4); head[1] = 0x80 | 126; head.writeUInt16BE(len, 2); }
    else { head = Buffer.alloc(10); head[1] = 0x80 | 127; head.writeBigUInt64BE(BigInt(len), 2); }
    head[0] = 0x80 | op;
    const mask = crypto.randomBytes(4);
    const m = Buffer.alloc(len);
    for (let i = 0; i < len; i++) m[i] = payload[i] ^ mask[i & 3];
    this.sock.write(Buffer.concat([head, mask, m]));
  }
  send(text) { this._send(0x1, Buffer.from(text, 'utf8')); }
}

// ------------------------------------------------------------ audio helper
class Helper {
  constructor() {
    this.seq = 0;
    this.pending = new Map();
    this.ready = false;
    this.queue = [];
    this.out = '';
    this.start();
  }
  start() {
    const mock = process.env.VOLPANEL_MOCK_HELPER;
    let cmd, args;
    if (mock) { cmd = process.execPath; args = [mock]; }
    else {
      cmd = 'powershell.exe';
      args = ['-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass', '-File',
        path.join(ROOT, 'helper', 'audio-helper.ps1')];
    }
    log('starting helper', cmd, args.join(' '));
    this.out = '';
    this.ready = false;
    let proc;
    try {
      proc = spawn(cmd, args, { windowsHide: true, stdio: ['pipe', 'pipe', 'pipe'] });
    } catch (e) {
      log('helper spawn failed', e);
      setTimeout(() => this.start(), 3000);
      return;
    }
    this.proc = proc;
    proc.stdout.setEncoding('utf8');
    proc.stdout.on('data', (d) => this._onData(d));
    proc.stderr.setEncoding('utf8');
    proc.stderr.on('data', (d) => log('helper stderr:', d.trim()));
    proc.stdin.on('error', () => { /* handled on exit */ });
    proc.on('error', (e) => log('helper error', e));
    proc.on('exit', (code) => {
      log('helper exited', code);
      this.ready = false;
      this.pending.forEach((p) => { clearTimeout(p.timer); p.reject(new Error('helper exited')); });
      this.pending.clear();
      setTimeout(() => this.start(), 2000);
    });
  }
  _onData(d) {
    this.out += d;
    let i;
    while ((i = this.out.indexOf('\n')) >= 0) {
      const line = this.out.slice(0, i).replace(/\r$/, '');
      this.out = this.out.slice(i + 1);
      if (line.length) this._onLine(line);
    }
  }
  _onLine(line) {
    const parts = line.split('\t');
    const id = parts[0];
    const status = parts[1];
    const payload = parts.slice(2).join('\t');
    if (status === 'READY') {
      this.ready = true;
      log('helper ready');
      const q = this.queue; this.queue = [];
      q.forEach((l) => this._write(l));
      return;
    }
    const p = this.pending.get(id);
    if (!p) return;
    this.pending.delete(id);
    clearTimeout(p.timer);
    if (status === 'OK') {
      try { p.resolve(payload ? JSON.parse(payload) : {}); }
      catch (e) { p.reject(new Error('bad helper reply: ' + payload)); }
    } else {
      p.reject(new Error(payload || 'helper error'));
    }
  }
  _write(line) {
    try { this.proc.stdin.write(line + '\n'); } catch (e) { log('helper write failed', e); }
  }
  request(cmd) {
    const args = Array.prototype.slice.call(arguments, 1).map((a) => String(a == null ? '' : a).replace(/[\t\r\n]/g, ' '));
    const id = String(++this.seq);
    const line = [id, cmd].concat(args).join('\t');
    return new Promise((resolve, reject) => {
      const timer = setTimeout(() => {
        this.pending.delete(id);
        reject(new Error('helper timeout: ' + cmd));
      }, 8000);
      this.pending.set(id, { resolve, reject, timer });
      if (this.ready) this._write(line); else this.queue.push(line);
    });
  }
}

// ---------------------------------------------------------------- settings
const MODES = ['focus', 'app', 'master', 'mic', 'brightness', 'desktop', 'altab', 'tabs', 'none'];
// Targets that are not a volume: each has a default name and a built-in picture.
const EXTRA_MODES = {
  brightness: { label: 'Brightness', icon: 'brightness' },
  desktop: { label: 'Desktop', icon: 'desktop' },
  altab: { label: 'Switch app', icon: 'altab' },
  tabs: { label: 'Browser tabs', icon: 'tabs' }
};
const ACTIONS = ['none', 'cycle', 'mute_target', 'mute_master', 'mute_mic', 'playpause', 'next', 'prev', 'stop',
  'toggle_device', 'launch', 'hotkey', 'lock', 'sleep', 'shutdown'];

const TARGET_DEFAULTS = {
  mode: 'focus', app: '', onlyApp: 'chrome.exe', label: '', step: 2, minTrim: 0, maxTrim: 100, curve: 'linear',
  iconMode: 'card',      // card (name, picture, % and bar) | auto (picture only) | custom | default
  customIcon: '', showText: true,
  outputIcon: 'auto'    // master only: auto | speakers | headphones | headset
};
const ACTION_DEFAULTS = { action: 'none', deviceA: '', deviceB: '', path: '', hotkey: '' };

function num(v, d) { const n = parseFloat(v); return isFinite(n) ? n : d; }
function clamp(v, lo, hi) { return Math.max(lo, Math.min(hi, v)); }

function normTarget(t) {
  const s = Object.assign({}, TARGET_DEFAULTS, t || {});
  if (MODES.indexOf(s.mode) < 0) s.mode = 'focus';
  s.app = String(s.app || '').trim();
  s.onlyApp = String(s.onlyApp == null ? '' : s.onlyApp).trim();
  s.label = String(s.label || '').trim().slice(0, 20);
  s.step = clamp(num(s.step, 2), 0.5, 25);
  s.minTrim = clamp(num(s.minTrim, 0), 0, 100);
  s.maxTrim = clamp(num(s.maxTrim, 100), 0, 100);
  if (s.maxTrim <= s.minTrim) { s.minTrim = 0; s.maxTrim = 100; }
  s.curve = s.curve === 'log' ? 'log' : 'linear';
  if (['card', 'auto', 'custom', 'default'].indexOf(s.iconMode) < 0) s.iconMode = 'auto';
  if (['auto', 'speakers', 'headphones', 'headset'].indexOf(s.outputIcon) < 0) s.outputIcon = 'auto';
  s.customIcon = typeof s.customIcon === 'string' ? s.customIcon : '';
  s.showText = !(s.showText === false || s.showText === 'false');
  return s;
}

function normAction(a) {
  const s = Object.assign({}, ACTION_DEFAULTS, a || {});
  if (ACTIONS.indexOf(s.action) < 0) s.action = 'none';
  s.deviceA = String(s.deviceA || ''); s.deviceB = String(s.deviceB || '');
  s.path = String(s.path || '').trim(); s.hotkey = String(s.hotkey || '').trim();
  return s;
}

// Reads current settings, and upgrades the older (v1.0) layout on the fly.
function getSettings(inst) {
  const raw = inst.settings || {};
  let targets;
  if (Array.isArray(raw.targets) && raw.targets.length) {
    targets = raw.targets.slice(0, 8).map(normTarget);
  } else {
    targets = [normTarget({
      mode: raw.dialMode, app: raw.appName, step: raw.step, minTrim: raw.minTrim,
      maxTrim: raw.maxTrim, curve: raw.curve, showText: raw.showTitle
    })];
  }
  let short = raw.short, long = raw.long;
  if (!short && raw.pressMode) {
    const legacy = { playpause: 1, next: 1, prev: 1, stop: 1, mute_target: 1, mute_master: 1, toggle_device: 1, launch: 1 };
    short = legacy[raw.pressMode]
      ? { action: raw.pressMode, deviceA: raw.deviceA, deviceB: raw.deviceB, path: raw.launchPath } : {};
  }
  return {
    targets: targets,
    invert: raw.invert === true || raw.invert === 'true',
    short: normAction(short),
    long: normAction(long),
    longMs: clamp(num(raw.longMs, 550), 250, 2000)
  };
}

function currentTarget(inst, s) {
  s = s || getSettings(inst);
  return s.targets[inst.idx % s.targets.length];
}

// What the audio helper needs to know to act on a target.
function helperTarget(t) {
  if (t.mode === 'focus') return { kind: 'focus', name: '' };
  if (t.mode === 'master') return { kind: 'master', name: '' };
  if (t.mode === 'mic') return { kind: 'mic', name: '' };
  if (t.mode === 'app' && t.app) return { kind: 'app', name: t.app };
  return null;
}

// Knob position p (0-100) <-> volume (minTrim..maxTrim), linear or audio taper.
function g(x, curve) { return curve === 'log' ? x * x : x; }
function ginv(y, curve) { return curve === 'log' ? Math.sqrt(y) : y; }
function volFromPos(p, t) { return t.minTrim + (t.maxTrim - t.minTrim) * g(p / 100, t.curve); }
function posFromVol(v, t) {
  const x = (clamp(v, t.minTrim, t.maxTrim) - t.minTrim) / (t.maxTrim - t.minTrim);
  return 100 * ginv(x, t.curve);
}

// ---------------------------------------------------------------- plugin
const args = (function (argv) {
  const o = {};
  for (let i = 0; i < argv.length; i++) {
    if (/^-/.test(argv[i]) && i + 1 < argv.length) { o[argv[i].replace(/^-+/, '')] = argv[i + 1]; i++; }
  }
  return o;
})(process.argv.slice(2));

const helper = new Helper();
const instances = new Map();   // context -> instance
let cardBroken = false;        // set if the card renderer is not available
const iconCache = new Map();   // "kind:name" -> base64 png ('' = none available)
let ws = null;

function readB64(file) {
  try { return fs.readFileSync(path.join(ROOT, 'static', file)).toString('base64'); } catch (e) { return ''; }
}
const BUILTIN_ICON = { master: readB64('master.png'), mic: readB64('mic.png'),
  master_muted: readB64('master_muted.png'), mic_muted: readB64('mic_muted.png'),
  brightness: readB64('brightness.png'), desktop: readB64('desktop.png'), altab: readB64('altab.png'), tabs: readB64('tabs.png'),
  headphones: readB64('headphones.png'), headphones_muted: readB64('headphones_muted.png'),
  headset: readB64('headset.png'), headset_muted: readB64('headset_muted.png'),
  master_0: readB64('master_0.png'), master_1: readB64('master_1.png'), master_2: readB64('master_2.png'), master_3: readB64('master_3.png') };

function send(obj) {
  try { ws.send(JSON.stringify(obj)); } catch (e) { log('send failed', e); }
}

function setTitle(ctx, title) {
  send({ event: 'setTitle', context: ctx, payload: { title: title, target: 0 } });
}

function setImage(ctx, b64) {
  const payload = { target: 0 };
  if (b64) payload.image = 'data:image/png;base64,' + b64;
  send({ event: 'setImage', context: ctx, payload: payload });
}

function newInstance(msg, prev) {
  return {
    action: msg.action,
    settings: (msg.payload && msg.payload.settings) || {},
    idx: prev ? prev.idx : 0,
    pendingTicks: 0, busy: false, polling: false,
    lastPress: 0, lastTitle: '', lastIconKey: '',
    down: false, downAt: 0, longTimer: null, longFired: false,
    lastDiagAt: 0, lastDiagName: ''
  };
}

function labelFor(t, st, full) {
  let n = t.label;
  if (!n) {
    if (EXTRA_MODES[t.mode]) n = EXTRA_MODES[t.mode].label;
    else if (t.mode === 'master') n = 'Master';
    else if (t.mode === 'mic') n = 'Mic';
    else if (st && st.label) n = st.label;
    else if (t.mode === 'app') n = t.app.replace(/\.exe$/i, '');
    else n = 'Focus';
  }
  return !full && n.length > 12 ? n.slice(0, 12) : n;
}

const MODE_NAME = { focus: 'Focused app', app: 'Specific app', master: 'Master volume', mic: 'Microphone',
  brightness: 'Brightness', desktop: 'Desktops', altab: 'Switch apps', tabs: 'Browser tabs', none: 'Nothing' };

function showState(ctx, t, st) {
  const inst = instances.get(ctx);
  if (!inst) return;
  if (st && st.found) inst.volCache = { key: t.mode + ':' + (t.app || ''), vol: st.vol, ts: Date.now() };
  let text = '';
  if (t.showText && !(t.iconMode === 'card' && !cardBroken)) {
    const lab = labelFor(t, st);
    if (!st || !st.found) text = lab + '\n--';
    else if (inst.banner) text = lab + '\n' + inst.banner;
    else if (st.text) text = lab + '\n' + st.text;
    else if (st.mute) text = lab + '\nMuted';
    else text = lab + '\n' + Math.round(st.vol) + '%';
  }
  if (inst.lastTitle !== text) { inst.lastTitle = text; setTitle(ctx, text); }
}

// Which picture the master knob uses for the current output device.
function outputKind(t, st) {
  if (t.outputIcon === 'speakers') return '';
  if (t.outputIcon === 'headphones' || t.outputIcon === 'headset') return t.outputIcon;
  if (st.form === 3) return 'headphones';
  if (st.form === 5 || st.form === 6) return 'headset';
  const n = String(st.dev || '');                    // many headsets report themselves as "speakers": go by name
  if (/head\s?set|hands[- ]?free|\bhfp\b/i.test(n)) return 'headset';
  if (/head\s?phone|earphone|earbud|airpods|\bbuds\b/i.test(n)) return 'headphones';
  return '';
}

// Keeps the knob's picture in step with the current target.
async function updateIcon(ctx, t, st) {
  const inst = instances.get(ctx);
  if (!inst) return;
  let key = 'default', b64 = '';
  if (t.iconMode === 'custom' && t.customIcon) {
    key = 'custom:' + t.customIcon.length + ':' + t.customIcon.slice(-24);
    b64 = t.customIcon;
  } else if (t.iconMode === 'auto' || t.iconMode === 'card') {
    if (t.mode === 'master' || t.mode === 'mic') {
      const muted = !!(st && st.found && st.mute);
      let variant = muted ? 'muted' : '';
      if (t.mode === 'master' && !muted && st && st.found) {
        // speaker with 0-3 sound waves, following where the knob sits in its range
        const pos = posFromVol(st.vol, t);
        variant = pos < 0.5 ? '0' : pos <= 33 ? '1' : pos <= 66 ? '2' : '3';
      }
      key = 'builtin:' + t.mode + ':' + variant;
      b64 = BUILTIN_ICON[t.mode + (variant ? '_' + variant : '')] || BUILTIN_ICON[t.mode];
      if (t.mode === 'master' && st && st.found) {
        // headphones / headset outputs get their own picture; speakers keep the speaker icon
        const dev = outputKind(t, st);
        if (inst.lastOutLog !== st.form + '|' + st.dev) { inst.lastOutLog = st.form + '|' + st.dev; log('output device: "' + (st.dev || '?') + '" form factor ' + st.form + ' -> ' + (dev || 'speakers')); }
        if (dev) { const v2 = muted ? 'muted' : ''; key = 'builtin:' + dev + ':' + v2; b64 = BUILTIN_ICON[dev + (v2 ? '_' + v2 : '')] || b64; }
      }
    } else if (EXTRA_MODES[t.mode]) {
      key = 'builtin:' + t.mode; b64 = BUILTIN_ICON[EXTRA_MODES[t.mode].icon] || '';
    } else if (t.mode === 'focus' || t.mode === 'app') {
      const name = t.mode === 'app' ? t.app.toLowerCase() : ((st && st.name) || '');
      if (name) {
        key = 'app:' + name;
        const ck = t.mode + ':' + name;
        if (!iconCache.has(ck)) {
          try {
            const r = await helper.request('icon', t.mode, t.app);
            iconCache.set(ck, r && r.png ? r.png : '');
          } catch (e) { iconCache.set(ck, ''); }
        }
        b64 = iconCache.get(ck) || '';
      }
    }
  }
  if (t.iconMode === 'card' && !cardBroken && t.mode !== 'none') {
    // One picture for the whole knob screen: name, icon, percentage and a level bar.
    const found = !!(st && st.found);
    const muted = found && !!st.mute;
    const pos = inst.banner ? -1 : !found ? 0 : st.noBar ? -1 : posFromVol(st.vol, t);
    const text = inst.banner ? inst.banner : !found ? '--' : st.text ? st.text : muted ? 'Muted' : Math.round(st.vol) + '%';
    const label = labelFor(t, st, true);
    const ckey = ['card', key, label, text, muted ? 1 : 0, Math.round(pos)].join('|');
    if (inst.lastIconKey === ckey) return;
    const seq = inst.iconSeq = (inst.iconSeq || 0) + 1;
    try {
      const r = await helper.request('card', label, text, pos, muted ? '1' : '0', b64 || '');
      if (!instances.get(ctx) || seq !== inst.iconSeq) return;   // a newer picture is already on its way
      if (!r || !r.png) throw new Error('empty card');
      inst.lastIconKey = ckey;
      setImage(ctx, r.png);
    } catch (e) {
      log('card picture failed, using plain icon:', e);
      cardBroken = true;
      inst.lastTitle = ''; inst.lastIconKey = '';
      showState(ctx, t, st);
      setImage(ctx, b64);
    }
    return;
  }
  if (!instances.get(ctx) || inst.lastIconKey === key) return;
  inst.lastIconKey = key;
  setImage(ctx, b64);
}


// ---------------------------------------------------------------- non-volume targets
async function extraGet(t) {
  switch (t.mode) {
    case 'brightness': {
      const r = await helper.request('bright', 'get');
      return { found: true, vol: r.vol, mute: false };
    }
    case 'desktop': {
      const r = await helper.request('desk', 'get');
      return { found: true, vol: 0, mute: false, noBar: true, text: (r.idx + 1) + ' / ' + r.count };
    }
    case 'altab': return { found: true, vol: 0, mute: false, noBar: true, text: 'Alt+Tab' };
    case 'tabs': return { found: true, vol: 0, mute: false, noBar: true, text: 'Tabs' };
    default: return null;
  }
}

function dirOf(n) { return n > 0 ? 1 : -1; }
const sleepMs = function (ms) { return new Promise(function (r) { setTimeout(r, ms); }); };

async function extraTurn(ctx, inst, t, ticks) {
  const n = Math.min(Math.abs(ticks), t.mode === 'brightness' ? 1 : 12);
  switch (t.mode) {
    case 'brightness': {
      const vc = inst.volCache;
      const fresh = vc && vc.key === 'brightness:' && Date.now() - vc.ts < 1500;
      const cur = fresh ? vc.vol : (await helper.request('bright', 'get')).vol;
      const np = clamp(posFromVol(cur, t) + ticks * t.step, 0, 100);
      const nv = Math.round(volFromPos(np, t));
      const r = await helper.request('bright', 'set', nv);
      const st = { found: true, vol: r.vol, mute: false };
      showState(ctx, t, st); updateIcon(ctx, t, st);
      break;
    }
    case 'desktop': {
      for (let i = 0; i < n; i++) { await helper.request('desk', dirOf(ticks) > 0 ? 'right' : 'left'); await sleepMs(110); }
      const st = await extraGet(t);
      showState(ctx, t, st); updateIcon(ctx, t, st);
      break;
    }
    case 'altab': {
      for (let i = 0; i < n; i++) await helper.request('altab', dirOf(ticks) > 0 ? 'next' : 'prev');
      clearTimeout(inst.altTimer);
      inst.altTimer = setTimeout(function () { helper.request('altab', 'commit').catch(function () { /* ignore */ }); }, 900);
      break;
    }
    case 'tabs': {
      for (let i = 0; i < n; i++) {
        const r = await helper.request('tab', dirOf(ticks) > 0 ? 'next' : 'prev', t.onlyApp);
        if (!r.ok) { send({ event: 'showAlert', context: ctx }); log('tabs: no window found for ' + (t.onlyApp || 'any app') + ' (front: ' + r.fg + ')'); break; }
      }
      clearTimeout(inst.tabTimer);
      inst.tabTimer = setTimeout(function () { helper.request('tab', 'restore').catch(function () { /* ignore */ }); }, 800);
      break;
    }
    default: break;
  }
}

async function flushDial(ctx) {
  const inst = instances.get(ctx);
  if (!inst || inst.busy) return;
  inst.busy = true;
  try {
    while (inst.pendingTicks !== 0) {
      if (inst.banner) { inst.banner = null; clearTimeout(inst.bannerTimer); inst.lastTitle = ''; inst.lastIconKey = ''; }
      const ticks = inst.pendingTicks;
      inst.pendingTicks = 0;
      const s = getSettings(inst);
      const t = currentTarget(inst, s);
      if (EXTRA_MODES[t.mode]) { await extraTurn(ctx, inst, t, ticks); continue; }
      const ht = helperTarget(t);
      if (!ht) continue;
      // Reuse the volume we just read or set (under 1.5 s old) so each turn needs one helper call, not two.
      const vc = inst.volCache;
      const fresh = vc && vc.key === t.mode + ':' + (t.app || '') && Date.now() - vc.ts < 1500;
      const st = fresh ? { found: true, vol: vc.vol } : await helper.request('get', ht.kind, ht.name);
      if (!st.found) { showState(ctx, t, st); continue; }
      const p = posFromVol(st.vol, t);
      const np = clamp(p + ticks * t.step, 0, 100);
      const nv = Math.round(volFromPos(np, t) * 10) / 10;
      const r = await helper.request('set', ht.kind, ht.name, nv);
      showState(ctx, t, r);
      updateIcon(ctx, t, r);
    }
  } catch (e) {
    log('dial error', e);
  } finally {
    inst.busy = false;
    if (inst.pendingTicks !== 0) flushDial(ctx);
  }
}

function onDial(ctx, ticks) {
  const inst = instances.get(ctx);
  if (!inst) return;
  const s = getSettings(inst);
  inst.pendingTicks += (s.invert ? -1 : 1) * ticks;
  flushDial(ctx);
}

function launch(p) {
  if (!p) return;
  try {
    const c = spawn('cmd.exe', ['/d', '/c', 'start', '""', '"' + p + '"'],
      { detached: true, stdio: 'ignore', windowsHide: true, windowsVerbatimArguments: true });
    c.unref();
  } catch (e) { log('launch failed', e); }
}

// Windows system commands. Shutdown starts a 15 second countdown; triggering it again cancels.
let shutdownAt = 0;
function sys(cmd, args) {
  const c = spawn(cmd, args, { detached: true, stdio: 'ignore', windowsHide: true });
  c.on('error', function (e) { log('system command failed', cmd, e); });
  c.unref();
}

async function runAction(ctx, a) {
  const inst = instances.get(ctx);
  if (!inst || a.action === 'none') return;
  try {
    switch (a.action) {
      case 'cycle': {
        const s = getSettings(inst);
        inst.idx = (inst.idx + 1) % s.targets.length;
        inst.lastTitle = ''; inst.lastIconKey = '';
        clearTimeout(inst.bannerTimer);
        if (s.targets.length > 1) {
          // briefly name the new input mode, then fall back to the normal view
          inst.banner = MODE_NAME[currentTarget(inst, s).mode] || '';
          inst.bannerTimer = setTimeout(function () {
            inst.banner = null; inst.lastTitle = ''; inst.lastIconKey = '';
            refresh(ctx, true).catch(function () { /* ignore */ });
          }, 1300);
        } else inst.banner = null;
        await refresh(ctx, true);
        break;
      }
      case 'mute_target': {
        const s = getSettings(inst);
        const t = currentTarget(inst, s);
        const ht = helperTarget(t);
        if (!ht) { send({ event: 'showAlert', context: ctx }); return; }
        { const ms = await helper.request('mute', ht.kind, ht.name); showState(ctx, t, ms); updateIcon(ctx, t, ms); }
        break;
      }
      case 'mute_master': await helper.request('mute', 'master', ''); break;
      case 'mute_mic': await helper.request('mute', 'mic', ''); break;
      case 'playpause': case 'next': case 'prev': case 'stop':
        await helper.request('media', a.action); break;
      case 'toggle_device':
        if (!a.deviceA || !a.deviceB) { send({ event: 'showAlert', context: ctx }); return; }
        await helper.request('toggledevice', a.deviceA, a.deviceB);
        break;
      case 'launch':
        if (!a.path) { send({ event: 'showAlert', context: ctx }); return; }
        launch(a.path);
        break;
      case 'hotkey':
        if (!a.hotkey) { send({ event: 'showAlert', context: ctx }); return; }
        await helper.request('hotkey', a.hotkey);
        break;
      case 'lock': sys('rundll32.exe', ['user32.dll,LockWorkStation']); break;
      case 'sleep': sys('rundll32.exe', ['powrprof.dll,SetSuspendState', '0,1,0']); break;
      case 'shutdown':
        if (Date.now() - shutdownAt < 15000) {          // already counting down: cancel it
          shutdownAt = 0;
          sys('shutdown.exe', ['/a']);
          log('shutdown cancelled');
          break;
        }
        shutdownAt = Date.now();
        sys('shutdown.exe', ['/s', '/t', '15', '/c', 'Volume Panel: shutting down in 15 seconds. Hold the knob again to cancel.']);
        log('shutdown started');
        send({ event: 'showAlert', context: ctx });
        return;
      default: return;
    }
    send({ event: 'showOk', context: ctx });
  } catch (e) {
    log('action error', a.action, e);
    send({ event: 'showAlert', context: ctx });
  }
}

// Short press fires on release when a long-press action is set, otherwise instantly.
function onDown(ctx) {
  const inst = instances.get(ctx);
  if (!inst) return;
  const now = Date.now();
  const s = getSettings(inst);
  if (s.long.action === 'none') {
    if (now - inst.lastPress < 150) return;   // the host can report one press twice
    inst.lastPress = now;
    runAction(ctx, s.short);
    return;
  }
  if (inst.down && now - inst.downAt < 3000) return;
  inst.down = true; inst.downAt = now; inst.longFired = false;
  clearTimeout(inst.longTimer);
  inst.longTimer = setTimeout(function () {
    if (!inst.down) return;
    inst.longFired = true;
    runAction(ctx, s.long);
  }, s.longMs);
}

function onUp(ctx) {
  const inst = instances.get(ctx);
  if (!inst || !inst.down) return;
  inst.down = false;
  clearTimeout(inst.longTimer);
  if (!inst.longFired) {
    const s = getSettings(inst);
    runAction(ctx, s.short);
  }
}

async function refresh(ctx, force) {
  const inst = instances.get(ctx);
  if (!inst || (!force && (inst.polling || inst.busy))) return;
  const s = getSettings(inst);
  const t = currentTarget(inst, s);
  const ht = helperTarget(t);
  inst.polling = true;
  try {
    if (EXTRA_MODES[t.mode]) {
      let st;
      try { st = await extraGet(t); } catch (e) { st = { found: false, vol: 0, mute: false }; }
      showState(ctx, t, st);
      await updateIcon(ctx, t, st);
      return;
    }
    if (!ht) {
      if (inst.lastTitle !== '') { inst.lastTitle = ''; setTitle(ctx, ''); }
      await updateIcon(ctx, t, null);
      return;
    }
    const st = await helper.request('get', ht.kind, ht.name);
    showState(ctx, t, st);
    await updateIcon(ctx, t, st);
    // Troubleshooting aid: if the focused app has no audio session, log what the helper sees.
    if ((ht.kind === 'focus' || ht.kind === 'app') && !st.found && st.name &&
        (st.name !== inst.lastDiagName || Date.now() - inst.lastDiagAt > 60000)) {
      inst.lastDiagName = st.name; inst.lastDiagAt = Date.now();
      try { log(ht.kind + ' miss (' + st.name + '), diagnostics:', JSON.stringify(await helper.request('diag'))); } catch (e) { /* ignore */ }
    }
  } catch (e) { /* helper not ready yet */ }
  finally { inst.polling = false; }
}

setInterval(function () {
  if (!helper.ready) return;
  instances.forEach(function (inst, ctx) { refresh(ctx); });
}, 1200);

async function sendLists(msg) {
  const payload = { devices: [], apps: [] };
  try { payload.devices = (await helper.request('devices')).devices || []; } catch (e) { log('devices failed', e); }
  try { payload.apps = (await helper.request('apps')).apps || []; } catch (e) { log('apps failed', e); }
  send({ event: 'sendToPropertyInspector', action: msg.action, context: msg.context, payload: payload });
}

function handle(msg) {
  const ctx = msg.context;
  switch (msg.event) {
    case 'willAppear': {
      instances.set(ctx, newInstance(msg, instances.get(ctx)));
      refresh(ctx, true);
      break;
    }
    case 'willDisappear': {
      const inst = instances.get(ctx);
      if (inst) clearTimeout(inst.longTimer);
      instances.delete(ctx);
      break;
    }
    case 'didReceiveSettings': {
      const inst = instances.get(ctx);
      if (inst) {
        inst.settings = (msg.payload && msg.payload.settings) || {};
        inst.lastTitle = ''; inst.lastIconKey = '';
        refresh(ctx, true);
      }
      break;
    }
    case 'dialRotate': onDial(ctx, num(msg.payload && msg.payload.ticks, 0)); break;
    case 'dialDown': case 'keyDown': onDown(ctx); break;
    case 'dialUp': case 'keyUp': onUp(ctx); break;
    case 'sendToPlugin':
      if (msg.payload && msg.payload.cmd === 'list') sendLists(msg);
      break;
    case 'systemDidWakeUp':
      instances.forEach(function (inst, c) { inst.lastTitle = ''; inst.lastIconKey = ''; refresh(c, true); });
      break;
    default: break;
  }
}

function main() {
  const port = parseInt(args.port, 10);
  if (!port || !args.pluginUUID || !args.registerEvent) {
    log('missing launch arguments', process.argv.slice(2));
    return;
  }
  ws = new WS('127.0.0.1', port);
  ws.on('open', function () {
    send({ event: args.registerEvent, uuid: args.pluginUUID });
    log('registered with host on port', port);
  });
  ws.on('message', function (text) {
    let msg;
    try { msg = JSON.parse(text); } catch (e) { return; }
    try { handle(msg); } catch (e) { log('handle error', e); }
  });
  ws.on('error', function (e) { log('ws error', e); });
  ws.on('close', function () { log('ws closed, exiting'); process.exit(0); });
}

main();
