import crypto from 'node:crypto';
import http from 'node:http';
import { openDatabase } from './db.mjs';
import {
  authenticateBearer,
  createRateLimiter,
  createSession,
  formatUser,
  hashPassword,
  hashToken,
  isValidUsername,
  normalizeUsername,
  verifyPassword,
} from './auth.mjs';

const MAX_BODY_BYTES = 2 * 1024 * 1024; // 2 MB

function sendJSON(res, statusCode, payload, extraHeaders = {}) {
  const body = JSON.stringify(payload);
  res.writeHead(statusCode, {
    'Content-Type': 'application/json; charset=utf-8',
    'Content-Length': Buffer.byteLength(body),
    'X-Content-Type-Options': 'nosniff',
    'Cache-Control': 'no-store',
    ...extraHeaders,
  });
  res.end(body);
}

function readJSONBody(req) {
  return new Promise((resolve, reject) => {
    const chunks = [];
    let total = 0;
    req.on('data', (chunk) => {
      total += chunk.length;
      if (total > MAX_BODY_BYTES) {
        reject(Object.assign(new Error('请求体过大'), { statusCode: 413 }));
        req.destroy();
        return;
      }
      chunks.push(chunk);
    });
    req.on('end', () => {
      if (chunks.length === 0) {
        resolve({});
        return;
      }
      try {
        resolve(JSON.parse(Buffer.concat(chunks).toString('utf8')));
      } catch {
        reject(Object.assign(new Error('无效的 JSON 请求体'), { statusCode: 400 }));
      }
    });
    req.on('error', reject);
  });
}

function clientIP(req) {
  if (process.env.TRUST_PROXY === '1') {
    const forwarded = req.headers['x-forwarded-for'];
    if (typeof forwarded === 'string' && forwarded.trim()) {
      return forwarded.split(',')[0].trim();
    }
  }
  return req.socket?.remoteAddress || 'unknown';
}

export function createApp({ db = openDatabase() } = {}) {
  const authRateLimit = createRateLimiter({ maxRequests: 25, windowMs: 60_000 });
  const allowedOrigins = new Set(
    (process.env.CORS_ALLOWED_ORIGINS || 'https://hanxusong.asia,https://studypal.hanxusong.asia')
      .split(',')
      .map((s) => s.trim().replace(/\/$/, ''))
      .filter((s) => s && s !== '*')
  );

  const server = http.createServer(async (req, res) => {
    const origin = (req.headers.origin || '').replace(/\/$/, '');
    const corsHeaders = {};
    if (origin && allowedOrigins.has(origin)) {
      corsHeaders['Access-Control-Allow-Origin'] = origin;
      corsHeaders['Vary'] = 'Origin';
      corsHeaders['Access-Control-Allow-Headers'] = 'Content-Type, Authorization';
      corsHeaders['Access-Control-Allow-Methods'] = 'GET, POST, PUT, PATCH, DELETE, OPTIONS';
    }

    if (req.method === 'OPTIONS') {
      res.writeHead(204, corsHeaders);
      res.end();
      return;
    }

    const url = new URL(req.url || '/', 'http://localhost');
    const pathname = url.pathname;

    try {
      if (req.method === 'GET' && pathname === '/health') {
        sendJSON(res, 200, { status: 'ok', service: 'studypal-api' }, corsHeaders);
        return;
      }

      // ── Auth: Register ──────────────────────────────────────────────
      if (req.method === 'POST' && pathname === '/api/v1/auth/register') {
        if (!authRateLimit(`reg:${clientIP(req)}`)) {
          sendJSON(res, 429, { error: '请求过于频繁，请稍后再试' }, corsHeaders);
          return;
        }
        const body = await readJSONBody(req);
        if (body.agreedPolicy === false) {
          sendJSON(res, 400, { error: '请先阅读并同意用户协议与隐私政策' }, corsHeaders);
          return;
        }
        const username = normalizeUsername(body.username);
        if (!isValidUsername(username)) {
          sendJSON(res, 400, { error: '账号名需为 3–48 位字母、数字、下划线或邮箱' }, corsHeaders);
          return;
        }
        const password = String(body.password || '');
        if (password.length < 6) {
          sendJSON(res, 400, { error: '密码至少需要 6 位字符' }, corsHeaders);
          return;
        }
        const existing = db.prepare('SELECT id FROM users WHERE username = ? LIMIT 1').get(username);
        if (existing) {
          sendJSON(res, 409, { error: '该账号名已被注册，请直接登录或更换账号名' }, corsHeaders);
          return;
        }

        const displayName = String(body.displayName || '').trim() || username;
        const email = username.includes('@') ? username : null;
        const { salt, hash } = hashPassword(password);
        const now = Date.now();
        const id = crypto.randomUUID();

        db.prepare(`
          INSERT INTO users (id, username, display_name, email, password_salt, password_hash, is_guest, created_at, last_login_at)
          VALUES (?, ?, ?, ?, ?, ?, 0, ?, ?)
        `).run(id, username, displayName, email, salt, hash, now, now);

        const session = createSession(db, id);
        const userRow = db.prepare('SELECT * FROM users WHERE id = ?').get(id);
        sendJSON(res, 201, { token: session.token, user: formatUser(userRow) }, corsHeaders);
        return;
      }

      // ── Auth: Login ─────────────────────────────────────────────────
      if (req.method === 'POST' && pathname === '/api/v1/auth/login') {
        const ip = clientIP(req);
        if (!authRateLimit(`login-ip:${ip}`)) {
          sendJSON(res, 429, { error: '登录尝试过于频繁，请稍后再试' }, corsHeaders);
          return;
        }
        const body = await readJSONBody(req);
        const username = normalizeUsername(body.username);
        const password = String(body.password || '');
        if (!username || !password) {
          sendJSON(res, 400, { error: '请输入账号名和密码' }, corsHeaders);
          return;
        }
        if (!authRateLimit(`login-u:${username}`)) {
          sendJSON(res, 429, { error: '该账号登录尝试过于频繁，请稍后再试' }, corsHeaders);
          return;
        }
        const row = db.prepare('SELECT * FROM users WHERE username = ? LIMIT 1').get(username);
        if (!row || !verifyPassword(password, row.password_salt, row.password_hash)) {
          sendJSON(res, 401, { error: '账号名或密码不正确' }, corsHeaders);
          return;
        }

        const now = Date.now();
        db.prepare('UPDATE users SET last_login_at = ? WHERE id = ?').run(now, row.id);
        row.last_login_at = now;

        const session = createSession(db, row.id);
        sendJSON(res, 200, { token: session.token, user: formatUser(row) }, corsHeaders);
        return;
      }

      // ── Auth: Guest Session ─────────────────────────────────────────
      if (req.method === 'POST' && pathname === '/api/v1/auth/guest') {
        if (!authRateLimit(`guest:${clientIP(req)}`)) {
          sendJSON(res, 429, { error: '请求过于频繁，请稍后再试' }, corsHeaders);
          return;
        }
        const body = await readJSONBody(req);
        if (body.agreedPolicy === false) {
          sendJSON(res, 400, { error: '请先阅读并同意用户协议与隐私政策' }, corsHeaders);
          return;
        }
        const now = Date.now();
        const id = `guest-${crypto.randomUUID()}`;
        db.prepare(`
          INSERT INTO users (id, username, display_name, email, password_salt, password_hash, is_guest, created_at, last_login_at)
          VALUES (?, NULL, '访客同学', NULL, '', '', 1, ?, ?)
        `).run(id, now, now);

        const session = createSession(db, id);
        const userRow = db.prepare('SELECT * FROM users WHERE id = ?').get(id);
        sendJSON(res, 201, { token: session.token, user: formatUser(userRow) }, corsHeaders);
        return;
      }

      // ── Authenticated Routes ────────────────────────────────────────
      const auth = authenticateBearer(db, req.headers.authorization);
      if (!auth) {
        sendJSON(res, 401, { error: '登录已失效，请重新登录' }, corsHeaders);
        return;
      }
      const userId = auth.user.id;

      if (req.method === 'GET' && pathname === '/api/v1/auth/me') {
        sendJSON(res, 200, { user: auth.user }, corsHeaders);
        return;
      }

      if (req.method === 'PATCH' && pathname === '/api/v1/auth/me') {
        const body = await readJSONBody(req);
        const displayName = String(body.displayName || '').trim();
        if (!displayName || displayName.length > 48) {
          sendJSON(res, 400, { error: '昵称需在 1–48 个字符之间' }, corsHeaders);
          return;
        }
        db.prepare('UPDATE users SET display_name = ? WHERE id = ?').run(displayName, userId);
        const updated = db.prepare('SELECT * FROM users WHERE id = ?').get(userId);
        sendJSON(res, 200, { user: formatUser(updated) }, corsHeaders);
        return;
      }

      if (req.method === 'POST' && pathname === '/api/v1/auth/upgrade') {
        if (!auth.user.isGuest) {
          sendJSON(res, 400, { error: '当前已是正式账号' }, corsHeaders);
          return;
        }
        const body = await readJSONBody(req);
        const username = normalizeUsername(body.username);
        if (!isValidUsername(username)) {
          sendJSON(res, 400, { error: '账号名需为 3–48 位字母、数字、下划线或邮箱' }, corsHeaders);
          return;
        }
        const password = String(body.password || '');
        if (password.length < 6) {
          sendJSON(res, 400, { error: '密码至少需要 6 位字符' }, corsHeaders);
          return;
        }
        const existing = db.prepare('SELECT id FROM users WHERE username = ? LIMIT 1').get(username);
        if (existing) {
          sendJSON(res, 409, { error: '该账号名已被注册，请更换账号名' }, corsHeaders);
          return;
        }
        const displayName = String(body.displayName || '').trim() || auth.user.displayName || username;
        const email = username.includes('@') ? username : null;
        const { salt, hash } = hashPassword(password);

        db.prepare(`
          UPDATE users
          SET username = ?, display_name = ?, email = ?, password_salt = ?, password_hash = ?, is_guest = 0
          WHERE id = ?
        `).run(username, displayName, email, salt, hash, userId);

        // Revoke old guest sessions and issue a fresh token.
        db.prepare('DELETE FROM sessions WHERE user_id = ?').run(userId);
        const session = createSession(db, userId);
        const updated = db.prepare('SELECT * FROM users WHERE id = ?').get(userId);
        sendJSON(res, 200, { token: session.token, user: formatUser(updated) }, corsHeaders);
        return;
      }

      if (req.method === 'POST' && pathname === '/api/v1/auth/logout') {
        db.prepare('DELETE FROM sessions WHERE token_hash = ?').run(auth.tokenHash);
        sendJSON(res, 200, { ok: true }, corsHeaders);
        return;
      }

      if (req.method === 'DELETE' && pathname === '/api/v1/auth/me') {
        db.prepare('DELETE FROM users WHERE id = ?').run(userId);
        sendJSON(res, 200, { ok: true }, corsHeaders);
        return;
      }

      // ── Cloud Sync (strictly scoped by owner_id = userId) ───────────
      if (req.method === 'GET' && pathname === '/api/v1/sync/snapshot') {
        const packs = db.prepare(
          'SELECT id, title, subtitle, mode, icon, is_builtin_trial, is_hidden, payload_json, created_at, updated_at FROM study_packs WHERE owner_id = ? ORDER BY updated_at DESC'
        ).all(userId).map((r) => ({
          id: r.id,
          title: r.title,
          subtitle: r.subtitle,
          mode: r.mode,
          icon: r.icon,
          isBuiltInTrial: Boolean(r.is_builtin_trial),
          isHidden: Boolean(r.is_hidden),
          payloadJSON: r.payload_json,
          createdAt: r.created_at,
          updatedAt: r.updated_at,
        }));

        const progress = db.prepare(
          'SELECT pack_id, progress_json, updated_at FROM study_progress WHERE owner_id = ?'
        ).all(userId).map((r) => ({
          packID: r.pack_id,
          progressJSON: r.progress_json,
          updatedAt: r.updated_at,
        }));

        const documents = db.prepare(
          'SELECT id, pack_id, title, filename, content, created_at FROM study_documents WHERE owner_id = ? ORDER BY created_at DESC'
        ).all(userId).map((r) => ({
          id: r.id,
          packID: r.pack_id,
          title: r.title,
          filename: r.filename,
          content: r.content,
          createdAt: r.created_at,
        }));

        sendJSON(res, 200, { packs, progress, documents }, corsHeaders);
        return;
      }

      if (pathname.startsWith('/api/v1/sync/packs/')) {
        const packId = decodeURIComponent(pathname.slice('/api/v1/sync/packs/'.length));
        if (!packId) {
          sendJSON(res, 400, { error: '缺少 pack id' }, corsHeaders);
          return;
        }
        if (req.method === 'PUT') {
          const body = await readJSONBody(req);
          const now = Date.now();
          db.prepare(`
            INSERT INTO study_packs (owner_id, id, title, subtitle, mode, icon, is_builtin_trial, is_hidden, payload_json, created_at, updated_at)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(owner_id, id) DO UPDATE SET
              title = excluded.title,
              subtitle = excluded.subtitle,
              mode = excluded.mode,
              icon = excluded.icon,
              is_hidden = excluded.is_hidden,
              payload_json = excluded.payload_json,
              updated_at = excluded.updated_at
          `).run(
            userId,
            packId,
            String(body.title || ''),
            String(body.subtitle || ''),
            String(body.mode || 'general'),
            String(body.icon || 'book.closed.fill'),
            body.isBuiltInTrial ? 1 : 0,
            body.isHidden ? 1 : 0,
            String(body.payloadJSON || '{}'),
            Number(body.createdAt) || now,
            now
          );
          sendJSON(res, 200, { ok: true }, corsHeaders);
          return;
        }
        if (req.method === 'DELETE') {
          db.prepare('DELETE FROM study_packs WHERE owner_id = ? AND id = ?').run(userId, packId);
          db.prepare('DELETE FROM study_progress WHERE owner_id = ? AND pack_id = ?').run(userId, packId);
          db.prepare('DELETE FROM study_documents WHERE owner_id = ? AND pack_id = ?').run(userId, packId);
          sendJSON(res, 200, { ok: true }, corsHeaders);
          return;
        }
      }

      if (pathname.startsWith('/api/v1/sync/progress/') && req.method === 'PUT') {
        const packId = decodeURIComponent(pathname.slice('/api/v1/sync/progress/'.length));
        const body = await readJSONBody(req);
        const now = Date.now();
        db.prepare(`
          INSERT INTO study_progress (owner_id, pack_id, progress_json, updated_at)
          VALUES (?, ?, ?, ?)
          ON CONFLICT(owner_id, pack_id) DO UPDATE SET
            progress_json = excluded.progress_json,
            updated_at = excluded.updated_at
        `).run(userId, packId, String(body.progressJSON || '{}'), now);
        sendJSON(res, 200, { ok: true }, corsHeaders);
        return;
      }

      if (pathname.startsWith('/api/v1/sync/documents/')) {
        const docId = decodeURIComponent(pathname.slice('/api/v1/sync/documents/'.length));
        if (req.method === 'PUT') {
          const body = await readJSONBody(req);
          const now = Date.now();
          db.prepare(`
            INSERT INTO study_documents (id, owner_id, pack_id, title, filename, content, created_at)
            VALUES (?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(id) DO UPDATE SET
              title = excluded.title,
              content = excluded.content
            WHERE owner_id = excluded.owner_id
          `).run(
            docId,
            userId,
            String(body.packID || ''),
            String(body.title || ''),
            String(body.filename || ''),
            String(body.content || ''),
            Number(body.createdAt) || now
          );
          sendJSON(res, 200, { ok: true }, corsHeaders);
          return;
        }
        if (req.method === 'DELETE') {
          db.prepare('DELETE FROM study_documents WHERE owner_id = ? AND id = ?').run(userId, docId);
          sendJSON(res, 200, { ok: true }, corsHeaders);
          return;
        }
      }

      sendJSON(res, 404, { error: 'Not Found' }, corsHeaders);
    } catch (err) {
      const code = err?.statusCode || 500;
      const msg = code < 500 ? err.message : '服务器内部错误';
      sendJSON(res, code, { error: msg }, corsHeaders);
    }
  });

  return { server, db };
}

if (import.meta.url === `file://${process.argv[1]}`) {
  const host = process.env.HOST || '0.0.0.0';
  const port = Number(process.env.PORT || 8788);
  const { server } = createApp();
  server.listen(port, host, () => {
    console.log(`StudyPal API listening on http://${host}:${port}`);
  });
}
