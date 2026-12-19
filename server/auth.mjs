import crypto from 'node:crypto';

const SESSION_TTL_MS = 30 * 24 * 60 * 60 * 1000; // 30 days
const USERNAME_RE = /^[a-z0-9._@-]{3,48}$/;

export function normalizeUsername(raw) {
  return String(raw || '').trim().toLowerCase();
}

export function isValidUsername(username) {
  return USERNAME_RE.test(username);
}

export function hashPassword(password, salt = crypto.randomBytes(16).toString('hex')) {
  const derived = crypto.scryptSync(String(password), salt, 64).toString('hex');
  return { salt, hash: derived };
}

export function verifyPassword(password, salt, expectedHash) {
  if (!salt || !expectedHash) return false;
  const derived = crypto.scryptSync(String(password), salt, 64);
  const expected = Buffer.from(expectedHash, 'hex');
  if (derived.length !== expected.length) return false;
  return crypto.timingSafeEqual(derived, expected);
}

export function hashToken(token) {
  return crypto.createHash('sha256').update(String(token)).digest('hex');
}

export function createSession(db, userId) {
  const token = crypto.randomBytes(32).toString('hex');
  const tokenHash = hashToken(token);
  const now = Date.now();
  const expiresAt = now + SESSION_TTL_MS;

  db.prepare(
    'INSERT INTO sessions (token_hash, user_id, expires_at, created_at) VALUES (?, ?, ?, ?)'
  ).run(tokenHash, userId, expiresAt, now);

  return { token, expiresAt };
}

export function authenticateBearer(db, authHeader) {
  if (!authHeader || !authHeader.startsWith('Bearer ')) return null;
  const token = authHeader.slice(7).trim();
  if (!token) return null;
  const tokenHash = hashToken(token);
  const now = Date.now();

  const row = db.prepare(`
    SELECT u.id, u.username, u.display_name, u.email, u.is_guest, u.role, u.created_at, u.last_login_at, s.expires_at
    FROM sessions s
    JOIN users u ON u.id = s.user_id
    WHERE s.token_hash = ?
    LIMIT 1
  `).get(tokenHash);

  if (!row) return null;
  if (row.expires_at <= now) {
    db.prepare('DELETE FROM sessions WHERE token_hash = ?').run(tokenHash);
    return null;
  }

  return {
    tokenHash,
    user: formatUser(row),
  };
}

export function formatUser(row) {
  return {
    id: row.id,
    username: row.username ?? null,
    displayName: row.display_name,
    email: row.email ?? null,
    isGuest: Boolean(row.is_guest),
    role: row.role === 'admin' ? 'admin' : 'user',
    createdAt: new Date(row.created_at).toISOString(),
    lastLoginAt: new Date(row.last_login_at).toISOString(),
  };
}

/**
 * Bootstrap or sync an admin password account from environment variables
 * (aligned with Wayfinder's ADMIN_USERNAME / ADMIN_PASSWORD convention).
 */
export function ensureAdminAccount(
  db,
  {
    username = process.env.ADMIN_USERNAME,
    password = process.env.ADMIN_PASSWORD,
  } = {}
) {
  const cleanUser = normalizeUsername(username);
  const cleanPass = String(password || '');
  if (!cleanUser || !cleanPass) return null;
  if (!isValidUsername(cleanUser)) {
    throw new Error('ADMIN_USERNAME 需为 3–48 位字母、数字、下划线或邮箱');
  }
  if (cleanPass.length < 8) {
    throw new Error('ADMIN_PASSWORD 至少需要 8 位字符');
  }

  const now = Date.now();
  const { salt, hash } = hashPassword(cleanPass);
  const existing = db.prepare('SELECT id FROM users WHERE username = ? LIMIT 1').get(cleanUser);
  if (existing) {
    db.prepare(`
      UPDATE users
      SET role = 'admin', is_guest = 0, password_salt = ?, password_hash = ?
      WHERE id = ?
    `).run(salt, hash, existing.id);
    return existing.id;
  }

  const id = crypto.randomUUID();
  const email = cleanUser.includes('@') ? cleanUser : null;
  db.prepare(`
    INSERT INTO users (id, username, display_name, email, password_salt, password_hash, is_guest, role, created_at, last_login_at)
    VALUES (?, ?, ?, ?, ?, ?, 0, 'admin', ?, ?)
  `).run(id, cleanUser, '管理员', email, salt, hash, now, now);
  return id;
}

export function createRateLimiter({ maxRequests = 30, windowMs = 60_000, maxKeys = 10_000 } = {}) {
  const buckets = new Map();
  return function allow(key) {
    const now = Date.now();
    let entry = buckets.get(key);
    if (!entry || now > entry.resetAt) {
      if (!entry && buckets.size >= maxKeys) {
        for (const [k, v] of buckets) {
          if (now > v.resetAt) buckets.delete(k);
        }
        if (buckets.size >= maxKeys) {
          const oldestKey = buckets.keys().next().value;
          if (oldestKey !== undefined) buckets.delete(oldestKey);
        }
      }
      entry = { count: 0, resetAt: now + windowMs };
      buckets.set(key, entry);
    }
    entry.count += 1;
    return entry.count <= maxRequests;
  };
}
