#!/usr/bin/env node
// Minimal Intel AMT KVM client: screen capture + keyboard/mouse input.
// Credentials: ~/.config/amt/giri.env or $AMT_ENV (see giri.env.example).
const fs = require('fs');
const net = require('net');
const crypto = require('crypto');
const zlib = require('zlib');
const path = require('path');

const ENV = process.env.AMT_ENV || path.join(process.env.HOME, '.config/amt/giri.env');
const env = {};
for (const line of fs.readFileSync(ENV, 'utf8').split('\n')) {
  const m = line.match(/^\s*([A-Z_]+)=(.*)$/);
  if (m) env[m[1]] = m[2].replace(/^['"]|['"]$/g, '');
}
const HOST = env.AMT_HOST, USER = env.AMT_USER, PASS = env.AMT_PASS;
if (!HOST || !USER || !PASS) { console.error('missing AMT_* in ' + ENV); process.exit(2); }

const md5 = (s) => crypto.createHash('md5').update(s).digest('hex');
const le32 = (v) => { const b = Buffer.alloc(4); b.writeUInt32LE(v >>> 0); return b; };
const be32 = (v) => { const b = Buffer.alloc(4); b.writeUInt32BE(v >>> 0); return b; };
const be16 = (v) => { const b = Buffer.alloc(2); b.writeUInt16BE(v & 0xffff); return b; };

function crc32(buf) {
  let c, crc = 0xffffffff;
  for (let i = 0; i < buf.length; i++) {
    c = (crc ^ buf[i]) & 0xff;
    for (let k = 0; k < 8; k++) c = c & 1 ? 0xedb88320 ^ (c >>> 1) : c >>> 1;
    crc = (crc >>> 8) ^ c;
  }
  return (crc ^ 0xffffffff) >>> 0;
}
function writePNG(file, rgba, w, h) {
  const raw = Buffer.alloc((w * 4 + 1) * h);
  for (let y = 0; y < h; y++) {
    raw[y * (w * 4 + 1)] = 0;
    rgba.copy(raw, y * (w * 4 + 1) + 1, y * w * 4, (y + 1) * w * 4);
  }
  const chunk = (type, data) => {
    const t = Buffer.from(type);
    const len = Buffer.alloc(4); len.writeUInt32BE(data.length);
    const crc = Buffer.alloc(4); crc.writeUInt32BE(crc32(Buffer.concat([t, data])));
    return Buffer.concat([len, t, data, crc]);
  };
  const ihdr = Buffer.alloc(13);
  ihdr.writeUInt32BE(w, 0); ihdr.writeUInt32BE(h, 4);
  ihdr[8] = 8; ihdr[9] = 6;
  const png = Buffer.concat([Buffer.from([137,80,78,71,13,10,26,10]), chunk('IHDR', ihdr), chunk('IDAT', zlib.deflateSync(raw)), chunk('IEND', Buffer.alloc(0))]);
  fs.writeFileSync(file, png);
}

class Kvm {
  constructor() {
    this.sock = null;
    this.rbuf = Buffer.alloc(0);
    this.redirAuth = null;
    this.rfbState = 0; // 0 handshake,1 sec,2 secres,3 init,4 updates
    this.acc = Buffer.alloc(0);
    this.width = 0; this.height = 0;
    this.fb = null;
    this.toSend = [];
    this.covered = null;
    this.pendingRects = 0;
    this.ready = false;
  }
  connect() {
    return new Promise((resolve, reject) => {
      this.sock = net.connect(16994, HOST, () => {
        this.sock.write(Buffer.from([0x10,0x01,0x00,0x00,0x4b,0x56,0x4d,0x52])); // start KVM redirection
      });
      this.sock.on('data', (d) => this.onData(d));
      this.sock.on('error', reject);
      this.sock.on('close', () => { if (process.env.KVM_DEBUG) console.error('SOCKET CLOSE closedByUs=', this.closedByUs, 'state=', this.rfbState, 'acc=', this.acc.length); if (!this.closedByUs) { reject(new Error('socket closed')); if (this._rejectReady) this._rejectReady(new Error('socket closed')); if (this._rejectFrame) this._rejectFrame(new Error('socket closed')); } });
      this._resolveReady = resolve;
      this._rejectReady = reject;
      setTimeout(() => reject(new Error('connect/handshake timeout')), 15000).unref();
    });
  }
  waitFrame() {
    return new Promise((resolve, reject) => {
      this._resolveFrame = resolve;
      this._rejectFrame = reject;
      if (this.finished) resolve();
      setTimeout(() => reject(new Error('frame timeout')), 15000).unref();
    });
  }
  sendRaw(buf) { if (this.sock && !this.sock.destroyed) this.sock.write(buf); }
  onData(d) {
    this.acc = Buffer.concat([this.acc, d]);
    this.pump();
  }
  pump() {
    // Redirection layer until established
    if (!this.ready) {
      while (this.acc.length >= 4) {
        const cmd = this.acc[0];
        if (cmd === 0x11) {
          if (this.acc.length < 13) return;
          const status = this.acc[1];
          if (status !== 0) return this.fail('redir start status ' + status);
          const oemlen = this.acc[12];
          if (this.acc.length < 13 + oemlen) return;
          this.acc = this.acc.slice(13 + oemlen);
          // query available auth
          this.sendRaw(Buffer.from([0x13,0,0,0,0,0,0,0,0]));
        } else if (cmd === 0x14) {
          if (this.acc.length < 9) return;
          const authDataLen = this.acc.readUInt32LE(5);
          if (this.acc.length < 9 + authDataLen) return;
          const status = this.acc[1], authType = this.acc[4];
          const authData = this.acc.slice(9, 9 + authDataLen);
          this.acc = this.acc.slice(9 + authDataLen);
          if (authType === 0) {
            if (!authData.includes(4)) return this.fail('digest auth not offered: ' + [...authData]);
            const uri = '/RedirectionService';
            const n = USER.length + uri.length + 8;
            const b = Buffer.concat([
              Buffer.from([0x13,0,0,0,0x04]), le32(n),
              Buffer.from([USER.length]), Buffer.from(USER, 'latin1'),
              Buffer.from([0,0, uri.length]), Buffer.from(uri, 'latin1'), Buffer.from([0,0,0,0])
            ]);
            this.sendRaw(b);
          } else if ((authType === 3 || authType === 4) && status === 1) {
            let p = 0;
            const rl = authData[p++], realm = authData.slice(p, p + rl).toString('latin1'); p += rl;
            const nl = authData[p++], nonce = authData.slice(p, p + nl).toString('latin1'); p += nl;
            let qop = '';
            if (authType === 4) { const ql = authData[p++]; qop = authData.slice(p, p + ql).toString('latin1'); p += ql; }
            const snc = '00000002';
            const cnonce = crypto.randomBytes(16).toString('hex');
            const extra = authType === 4 ? snc + ':' + cnonce + ':' + qop + ':' : '';
            const digest = md5(md5(USER + ':' + realm + ':' + PASS) + ':' + nonce + ':' + extra + md5('POST:/RedirectionService'));
            const uri = '/RedirectionService';
            const lenFields = [USER, realm, nonce, uri, cnonce, snc, digest];
            const parts = [Buffer.from([0x13,0,0,0,authType])];
            let total = USER.length + realm.length + nonce.length + uri.length + cnonce.length + snc.length + digest.length + 7 + (authType === 4 ? qop.length + 1 : 0);
            parts.push(le32(total));
            for (const s of lenFields) { parts.push(Buffer.from([s.length]), Buffer.from(s, 'latin1')); }
            if (authType === 4) { parts.push(Buffer.from([qop.length]), Buffer.from(qop, 'latin1')); }
            this.sendRaw(Buffer.concat(parts));
          } else if (status === 0) {
            this.sendRaw(Buffer.from([0x40,0,0,0,0,0,0,0]));
          } else return this.fail('redir auth status ' + status + ' type ' + authType);
        } else if (cmd === 0x41) {
          if (this.acc.length < 8) return;
          this.acc = this.acc.slice(8);
          this.ready = true;
          this.onRfbData();
          return;
        } else if (cmd === 0x2B) {
          if (this.acc.length < 8) return;
          this.acc = this.acc.slice(8);
        } else if (cmd === 0xF0) {
          this.acc = this.acc.slice(1);
        } else if (cmd === 0x2A) {
          if (this.acc.length < 10) return;
          const cs = 10 + this.acc[9] * 256 + this.acc[8];
          if (this.acc.length < cs) return;
          this.acc = this.acc.slice(cs);
        } else if (cmd === 0x21) {
          if (this.acc.length < 23) return;
          this.acc = this.acc.slice(23);
        } else return this.fail('unknown redir cmd 0x' + cmd.toString(16));
      }
      return;
    }
    this.onRfbData();
  }
  fail(msg) { if (process.env.KVM_DEBUG) console.error('FAIL', msg); if (this._rejectReady) this._rejectReady(new Error(msg)); this.close(); }
  onRfbData() {
    while (this.acc.length > 0) {
      if (this.rfbState === 0) {
        if (this.acc.length < 12) return;
        this.acc = this.acc.slice(12);
        this.sendRaw(Buffer.from('RFB 003.008\n'));
        this.rfbState = 1;
      } else if (this.rfbState === 1) {
        if (this.acc.length < 1) return;
        const n = this.acc[0];
        if (this.acc.length < n + 1) return;
        this.acc = this.acc.slice(n + 1);
        this.sendRaw(Buffer.from([1]));
        this.rfbState = 2;
      } else if (this.rfbState === 2) {
        if (this.acc.length < 4) return;
        const ok = this.acc.readUInt32BE(0);
        this.acc = this.acc.slice(4);
        if (ok !== 0) return this.fail('RFB security result ' + ok);
        this.sendRaw(Buffer.from([1]));
        this.rfbState = 3;
      } else if (this.rfbState === 3) {
        if (this.acc.length < 24) return;
        const w = this.acc.readUInt16BE(0), h = this.acc.readUInt16BE(2);
        const namelen = this.acc.readUInt32BE(20);
        if (this.acc.length < 24 + namelen) return;
        this.acc = this.acc.slice(24 + namelen);
        this.width = w; this.height = h;
        this.fb = Buffer.alloc(w * h * 4);
        this.covered = new Uint8Array(w * h);
        // Encodings: RLE(16), RAW(0), DesktopSize(-223)
        const enc = [16, 0, -223];
        const msg = [Buffer.from([2,0]), be16(enc.length)];
        for (const e of enc) msg.push(be32(e));
        this.sendRaw(Buffer.concat(msg));
        this.rfbState = 4;
        this.sendFBU(0); // full refresh
        if (this._resolveReady) { this._resolveReady(); this._resolveReady = null; }
      } else if (this.rfbState === 4) {
        if (this.acc.length < 4) return;
        const type = this.acc[0];
        if (type === 0) {
          const n = this.acc.readUInt16BE(2);
          this.acc = this.acc.slice(4);
          this.pendingRects = n;
          this.rfbState = 10; // rectangles
        } else if (type === 2) {
          this.acc = this.acc.slice(1);
        } else if (type === 3) {
          if (this.acc.length < 8) return;
          const len = this.acc.readUInt32BE(4);
          if (this.acc.length < 8 + len) return;
          this.acc = this.acc.slice(8 + len);
        } else return this.fail('RFB msg type ' + type);
      } else if (this.rfbState === 10) {
        if (this.pendingRects === 0) {
          this.rfbState = 4;
          this.checkDone();
          continue;
        }
        if (this.acc.length < 12) return;
        const x = this.acc.readUInt16BE(0), y = this.acc.readUInt16BE(2);
        const w = this.acc.readUInt16BE(4), h = this.acc.readUInt16BE(6);
        const enc = this.acc.readUInt32BE(8);
        let size = 12;
        if (enc === 0) {
          size = 12 + w * h * 2;
          if (this.acc.length < size) return;
          this.decodeRaw(this.acc, 12, x, y, w, h);
        } else if (enc === 16) {
          if (this.acc.length < 16) return;
          const datalen = this.acc.readUInt32BE(12);
          if (this.acc.length < 16 + datalen) return;
          size = 16 + datalen;
          this.decodeRLE(this.acc.slice(16, 16 + datalen), x, y, w, h);
        } else if (enc === 0xffffff21) {
          this.width = w; this.height = h;
          this.fb = Buffer.alloc(w * h * 4);
          this.covered = new Uint8Array(w * h);
          this.sendFBU(0);
        } else return this.fail('RFB encoding ' + enc);
        this.acc = this.acc.slice(size);
        this.pendingRects--;
        if (this.pendingRects === 0) this.checkDone();
      }
    }
  }
  sendFBU(incremental) {
    this.sendRaw(Buffer.concat([Buffer.from([3, incremental, 0,0,0,0]), be16(this.width), be16(this.height)]));
  }
  putPixel16(v, idx) {
    const p = idx * 4;
    this.fb[p] = (v >> 8) & 0xf8;
    this.fb[p+1] = (v >> 3) & 0xfc;
    this.fb[p+2] = (v & 0x1f) << 3;
    this.fb[p+3] = 0xff;
  }
  markCovered(x, y, w, h) {
    for (let yy = y; yy < y + h; yy++) {
      if (yy >= this.height) break;
      const start = yy * this.width + x;
      this.covered.fill(1, start, Math.min(yy * this.width + x + w, this.width * this.height));
    }
  }
  putTile(buf, x, y, w, h) {
    for (let yy = 0; yy < h; yy++) {
      const dy = y + yy;
      if (dy >= this.height) break;
      for (let xx = 0; xx < w; xx++) {
        const dx = x + xx;
        if (dx >= this.width) break;
        const i = yy * w + xx;
        const p = (dy * this.width + dx) * 4;
        this.fb[p] = buf[i*4]; this.fb[p+1] = buf[i*4+1]; this.fb[p+2] = buf[i*4+2]; this.fb[p+3] = 255;
      }
    }
    this.markCovered(x, y, w, h);
  }
  decodeRaw(acc, ptr, x, y, w, h) {
    const tile = Buffer.alloc(w * h * 4);
    for (let i = 0; i < w * h; i++) {
      const v = acc[ptr] | (acc[ptr+1] << 8); ptr += 2;
      tile[i*4] = (v >> 8) & 0xf8; tile[i*4+1] = (v >> 3) & 0xfc; tile[i*4+2] = (v & 0x1f) << 3; tile[i*4+3] = 255;
    }
    this.putTile(tile, x, y, w, h);
  }
  decodeLRE(data, ptr, x, y, w, h) {
    const s = w * h;
    const tile = Buffer.alloc(s * 4);
    const set16 = (v, i) => { if (i >= s) return; tile[i*4]=(v>>8)&0xf8; tile[i*4+1]=(v>>3)&0xfc; tile[i*4+2]=(v&0x1f)<<3; tile[i*4+3]=255; };
    const sub = data[ptr++];
    if (sub === 0) {
      for (let i = 0; i < s; i++) { const v = data[ptr] | (data[ptr+1] << 8); ptr += 2; set16(v, i); }
    } else if (sub === 1) {
      const v = data[ptr] | (data[ptr+1] << 8);
      for (let i = 0; i < s; i++) set16(v, i);
    } else if (sub > 1 && sub < 17) {
      const pal = [];
      for (let i = 0; i < sub; i++) { pal.push(data[ptr] | (data[ptr+1] << 8)); ptr += 2; }
      let br = 4, bm = 15;
      if (sub === 2) { br = 1; bm = 1; } else if (sub <= 4) { br = 2; bm = 3; }
      let rc = 0;
      while (rc < s && ptr < data.length) {
        const v = data[ptr++];
        for (let i = 8 - br; i >= 0 && rc < s; i -= br) set16(pal[(v >> i) & bm], rc++);
      }
    } else if (sub === 128) {
      let rc = 0;
      while (rc < s && ptr < data.length) {
        const v = data[ptr] | (data[ptr+1] << 8); ptr += 2;
        let run = 1, xlen;
        do { xlen = data[ptr++]; run += xlen; } while (xlen === 255);
        for (let i = 0; i < run && rc < s; i++) set16(v, rc++);
      }
    } else if (sub > 129) {
      const pal = [];
      for (let i = 0; i < sub - 128; i++) { pal.push(data[ptr] | (data[ptr+1] << 8)); ptr += 2; }
      let rc = 0;
      while (rc < s && ptr < data.length) {
        let index = data[ptr++];
        const v = pal[index % 128];
        let run = 1;
        if (index > 127) { let xlen; do { xlen = data[ptr++]; run += xlen; } while (xlen === 255); }
        for (let i = 0; i < run && rc < s; i++) set16(v, rc++);
      }
    } else {
      throw new Error('unknown LRE subencoding ' + sub);
    }
    this.putTile(tile, x, y, w, h);
  }
  decodeRLE(buf, x, y, w, h) {
    const datalen = buf.length;
    if (process.env.KVM_DEBUG) console.error('RLE', w, h, 'at', x, y, 'len', datalen, 'head', buf.slice(0, 16).toString('hex'));
    if (datalen > 5 && buf[0] === 0 && buf.readUInt16LE(1) === datalen - 5) {
      this.decodeLRE(buf, 5, x, y, w, h);
    } else {
      const opts = { finishFlush: zlib.constants.Z_SYNC_FLUSH };
      let out;
      try { out = zlib.inflateSync(buf, opts); }
      catch (e) { out = zlib.inflateRawSync(buf, opts); }
      this.decodeLRE(out, 0, x, y, w, h);
    }
  }
  checkDone() {
    if (this.onUpdate) this.onUpdate();
    if (!this.finished && this.covered && this.covered.every(v => v === 1)) {
      this.finished = true;
      if (this._resolveFrame) this._resolveFrame();
    }
  }
  // ---- input ----
  send(buf) { this.sendRaw(buf); return new Promise(r => setTimeout(r, 200)); }
  keyEvent(keysym, down) { return this.send(Buffer.concat([Buffer.from([4, down ? 1 : 0, 0, 0]), be32(keysym)])); }
  async sendKeySym(keysym) { await this.keyEvent(keysym, 1); await this.keyEvent(keysym, 0); }
  async sendCombo(combo) {
    const names = {
      ctrl:0xffe3, control:0xffe3, shift:0xffe1, alt:0xffe9, meta:0xffe7, win:0xffe7,
      enter:0xff0d, return:0xff0d, tab:0xff09, esc:0xff1b, escape:0xff1b, backspace:0xff08,
      delete:0xffff, del:0xffff, insert:0xff63, home:0xff50, end:0xff57, pageup:0xff55, pagedown:0xff56,
      left:0xff51, up:0xff52, right:0xff53, down:0xff54, space:32,
      f1:0xffbe, f2:0xffbf, f3:0xffc0, f4:0xffc1, f5:0xffc2, f6:0xffc3, f7:0xffc4, f8:0xffc5, f9:0xffc6, f10:0xffc7, f11:0xffc8, f12:0xffc9,
      pause:19, capslock:0xffe5, numlock:0xff7f, scrolllock:0xff14, printscreen:0xff61
    };
    const parts = combo.split('+').map(s => s.toLowerCase());
    const syms = parts.map(p => names[p] !== undefined ? names[p] : p.length === 1 ? p.charCodeAt(0) : (() => { throw new Error('unknown key ' + p); })());
    for (const s of syms) await this.keyEvent(s, 1);
    for (const s of syms.slice().reverse()) await this.keyEvent(s, 0);
  }
  async typeText(text) {
    const map = {
      '!': ['1',true], '@': ['2',true], '#': ['3',true], '$': ['4',true], '%': ['5',true], '^': ['6',true], '&': ['7',true], '*': ['8',true], '(': ['9',true], ')': ['0',true],
      '_': ['-',true], '+': ['=',true], '{': ['[',true], '}': [']',true], '|': ['\\',true], ':': [';',true], '"': ["'",true], '<': [',',true], '>': ['.',true], '?': ['/',true], '~': ['`',true],
      ' ': [' ',false], '\n': ['\n',false], '\t': ['\t',false]
    };
    for (const ch of text) {
      if (ch === '\n') { await this.sendKeySym(0xff0d); continue; }
      if (ch === '\t') { await this.sendKeySym(0xff09); continue; }
      let base = ch, shift = false;
      if (ch >= 'A' && ch <= 'Z') { shift = true; }
      else if (map[ch]) { base = map[ch][0]; shift = map[ch][1]; }
      if (shift) await this.keyEvent(0xffe1, 1);
      await this.sendKeySym(ch === '\n' ? 0xff0d : base.charCodeAt(0));
      if (shift) await this.keyEvent(0xffe1, 0);
    }
  }
  async mouse(buttonmask, x, y) {
    await this.send(Buffer.concat([Buffer.from([5, buttonmask & 0xff]), be16(x), be16(y)]));
  }
  async click(x, y, button = 'left') {
    const bit = { left: 1, middle: 2, right: 4 }[button] || 1;
    await this.mouse(0, x, y);
    await this.mouse(bit, x, y);
    await this.mouse(0, x, y);
  }
  async wheel(x, y, dir) {
    const bit = dir === 'up' ? 8 : 16;
    await this.mouse(bit, x, y);
    await this.mouse(0, x, y);
  }
  close() {
    this.closedByUs = true;
    if (this.sock) this.sock.destroy();
  }
}

async function main() {
  const [cmd, ...args] = process.argv.slice(2);
  if (!cmd || cmd === '-h' || cmd === '--help') {
    console.log(`usage: node kvm.js <command>\n  shot <out.png>\n  type <text>\n  key <combo>   e.g. enter, f2, ctrl+p, ctrl+alt+del\n  move <x> <y>\n  click <x> <y> [left|right|middle]\n  wheel <x> <y> up|down`);
    return;
  }
  const k = new Kvm();
  await k.connect();
  try {
    await k.waitFrame();
    await new Promise(r => setTimeout(r, 200));
    if (cmd === 'shot') {
      const out = args[0] || `kvm-${Date.now()}.png`;
      writePNG(out, k.fb, k.width, k.height);
      console.log(out, k.width + 'x' + k.height);
    } else if (cmd === 'record') {
      const dir = args[0] || 'kvm-frames';
      const secs = parseFloat(args[1] || '10');
      const scale = parseInt(args[2] || '1', 10);
      const sw = Math.floor(k.width / scale), sh = Math.floor(k.height / scale);
      fs.mkdirSync(dir, { recursive: true });
      let idx = 0;
      const write = () => {
        if (scale === 1) { writePNG(`${dir}/f${String(idx++).padStart(4, '0')}.png`, k.fb, k.width, k.height); return; }
        const out = Buffer.alloc(sw * sh * 4);
        for (let y = 0; y < sh; y++) {
          for (let x = 0; x < sw; x++) {
            const si = ((y * scale) * k.width + x * scale) * 4;
            const di = (y * sw + x) * 4;
            out[di] = k.fb[si]; out[di+1] = k.fb[si+1]; out[di+2] = k.fb[si+2]; out[di+3] = 255;
          }
        }
        writePNG(`${dir}/f${String(idx++).padStart(4, '0')}.png`, out, sw, sh);
      };
      write();
      const t0 = Date.now();
      k.onUpdate = () => {
        if (Date.now() - t0 < secs * 1000) k.sendFBU(1);
        else k.close();
        write();
      };
      k.sendFBU(1);
      await new Promise(r => setTimeout(r, secs * 1000));
      console.log(dir, idx, 'frames');
    } else if (cmd === 'type') {
      // AMT KVM swallows the first key event after connect; send harmless Shift first.
      await k.keyEvent(0xffe1, 1); await k.keyEvent(0xffe1, 0);
      await k.typeText(args.join(' '));
    } else if (cmd === 'key') {
      await k.keyEvent(0xffe1, 1); await k.keyEvent(0xffe1, 0);
      await k.sendCombo(args[0]);
    } else if (cmd === 'move') {
      await k.mouse(0, parseInt(args[0]), parseInt(args[1]));
    } else if (cmd === 'click') {
      await k.click(parseInt(args[0]), parseInt(args[1]), args[2] || 'left');
    } else if (cmd === 'wheel') {
      await k.wheel(parseInt(args[0]), parseInt(args[1]), args[2] || 'down');
    } else throw new Error('unknown command ' + cmd);
    await new Promise(r => setTimeout(r, 300));
  } finally {
    k.close();
  }
}
main().catch(e => { console.error('ERROR:', e.message); process.exit(1); });
