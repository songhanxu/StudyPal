import crypto from 'node:crypto';
import http from 'node:http';
import { openDatabase } from './db.mjs';
import {
  authenticateBearer,
  createRateLimiter,
  createSession,
  ensureAdminAccount,
  formatUser,
  hashPassword,
  hashToken,
  isValidUsername,
  normalizeUsername,
  verifyPassword,
} from './auth.mjs';

const MAX_BODY_BYTES = 2 * 1024 * 1024; // 2 MB

function isEnglishRequest(req) {
  const header = String(req.headers['accept-language'] || '').trim().toLowerCase();
  if (!header) return false;
  const primary = header.split(',')[0].trim();
  return primary.startsWith('en');
}

function localizeServerError(message, isEn) {
  if (!isEn || typeof message !== 'string') return message;
  const exactMap = {
    '请求体过大': 'Request payload is too large.',
    '无效的 JSON 请求体': 'Invalid JSON request body.',
    '请求过于频繁，请稍后再试': 'Too many requests. Please try again later.',
    '请求过于频繁，请稍后再试。': 'Too many requests. Please try again later.',
    '请先阅读并同意用户协议与隐私政策': 'Please read and agree to the Terms of Service and Privacy Policy first.',
    '账号名需为 3–48 位字母、数字、下划线或邮箱': 'Username must be 3–48 characters (letters, numbers, underscore, or email).',
    '密码至少需要 6 位字符': 'Password must be at least 6 characters.',
    '该账号名已被注册，请直接登录或更换账号名': 'This username is already registered. Please sign in or choose another.',
    '该账号名已被注册，请更换账号名': 'This username is already taken. Please choose another.',
    '登录尝试过于频繁，请稍后再试': 'Too many sign-in attempts. Please try again later.',
    '该账号登录尝试过于频繁，请稍后再试': 'Too many sign-in attempts for this account. Please try again later.',
    '请输入账号名和密码': 'Please enter your username and password.',
    '账号名或密码不正确': 'Incorrect username or password.',
    '登录已失效，请重新登录': 'Session expired. Please sign in again.',
    '昵称需在 1–48 个字符之间': 'Display name must be between 1 and 48 characters.',
    '当前已是正式账号': 'This account is already a registered account.',
    '缺少 pack id': 'Missing study pack ID.',
    '服务器内部错误': 'Internal server error.',
    '官方试用模型暂未在服务端配置，请切换到端侧模型或自定义模型。':
      'Official trial model is not configured on the server yet. Switch to On-Device or Custom Model.',
    'AI 服务当前并发繁忙或上一条请求尚未完成，请稍候再试。':
      'AI service is busy or your previous request is still running. Please try again shortly.',
    '输入内容为空或超出长度限制（最多 20,000 字符）。':
      'Input is empty or exceeds the 20,000-character limit.',
    '官方模型响应超时，请稍后重试。': 'Official model timed out. Please try again.',
    '官方模型调用失败，请稍后重试。': 'Official model request failed. Please try again.',
    '官方模型未返回有效文本，请重试': 'Official model returned empty text. Please try again.',
  };
  if (exactMap[message]) return exactMap[message];
  if (message.startsWith('访客今日免费试用额度')) {
    return 'Daily guest trial quota reached. Upgrade to a registered account for higher daily quota, or switch to On-Device / Custom Model.';
  }
  if (message.startsWith('今日官方模型免费额度已用完')) {
    return 'Daily official model quota reached. Resets at midnight (UTC+8), or switch to On-Device / Custom Model.';
  }
  if (message.startsWith('官方模型调用失败：')) {
    return 'Official model error: ' + message.slice('官方模型调用失败：'.length);
  }
  return message;
}

function sendJSON(res, statusCode, payload, extraHeaders = {}, req = null) {
  let finalPayload = payload;
  if (req && payload && typeof payload === 'object' && typeof payload.error === 'string' && isEnglishRequest(req)) {
    finalPayload = { ...payload, error: localizeServerError(payload.error, true) };
  }
  const body = JSON.stringify(finalPayload);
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

function resolveOfficialAIConfig(override = {}) {
  const baseURL = String(
    override.baseURL ?? process.env.OFFICIAL_AI_BASE_URL ?? process.env.LLM_BASE_URL ?? ''
  ).trim().replace(/\/+$/, '');
  const apiKey = String(
    override.apiKey ?? process.env.OFFICIAL_AI_API_KEY ?? process.env.LLM_API_KEY ?? ''
  ).trim();
  const model = String(
    override.model ?? process.env.OFFICIAL_AI_MODEL ?? process.env.LLM_MODEL ?? ''
  ).trim();
  const displayName =
    String(override.displayName ?? process.env.OFFICIAL_AI_DISPLAY_NAME ?? '').trim() ||
    model ||
    '学伴官方模型';
  const dailyLimitUser = Math.max(
    1,
    Number.parseInt(
      String(
        override.dailyLimitUser ??
          process.env.AI_MEMBER_DAILY ??
          process.env.OFFICIAL_AI_DAILY_LIMIT_USER ??
          '30'
      ),
      10
    ) || 30
  );
  const dailyLimitGuest = Math.max(
    1,
    Number.parseInt(
      String(
        override.dailyLimitGuest ??
          process.env.AI_GUEST_DAILY ??
          process.env.OFFICIAL_AI_DAILY_LIMIT_GUEST ??
          '5'
      ),
      10
    ) || 5
  );
  const dailyLimitTotal = Math.max(
    1,
    Number.parseInt(String(override.dailyLimitTotal ?? process.env.AI_TOTAL_DAILY ?? '500'), 10) || 500
  );
  const dailyTokenBudget = Math.max(
    1,
    Number.parseInt(String(override.dailyTokenBudget ?? process.env.AI_TOTAL_TOKENS ?? '1000000'), 10) || 1_000_000
  );
  const concurrency = Math.max(
    1,
    Number.parseInt(String(override.concurrency ?? process.env.AI_CONCURRENCY ?? '4'), 10) || 4
  );
  const timeoutMs = Math.max(
    5_000,
    Number.parseInt(String(override.timeoutMs ?? process.env.OFFICIAL_AI_TIMEOUT_MS ?? '60000'), 10) || 60_000
  );
  const available = Boolean(baseURL && apiKey && model);
  return {
    baseURL,
    apiKey,
    model,
    displayName,
    dailyLimitUser,
    dailyLimitGuest,
    dailyLimitTotal,
    dailyTokenBudget,
    concurrency,
    timeoutMs,
    available,
  };
}

function getUsageRow(db, date, scope) {
  const row = db
    .prepare('SELECT request_count, token_count FROM ai_usage WHERE usage_date = ? AND scope = ?')
    .get(date, scope);
  return {
    requests: Number(row?.request_count || 0),
    tokens: Number(row?.token_count || 0),
  };
}

function computeAIStatus(db, aiConfig, user, date) {
  const isAdmin = user.role === 'admin';
  const dailyLimit = user.isGuest ? aiConfig.dailyLimitGuest : aiConfig.dailyLimitUser;
  const mine = getUsageRow(db, date, user.id);
  const global = getUsageRow(db, date, '*');
  const remainingToday = isAdmin
    ? null
    : global.tokens >= aiConfig.dailyTokenBudget
      ? 0
      : Math.max(0, Math.min(dailyLimit - mine.requests, aiConfig.dailyLimitTotal - global.requests));

  return {
    available: aiConfig.available,
    modelName: aiConfig.displayName,
    role: user.role,
    unlimited: isAdmin,
    dailyLimit,
    usedToday: mine.requests,
    remainingToday,
    isGuest: user.isGuest,
    resetTimezone: 'Asia/Shanghai',
  };
}

function currentUsageDate() {
  return new Intl.DateTimeFormat('en-CA', {
    timeZone: 'Asia/Shanghai',
    year: 'numeric',
    month: '2-digit',
    day: '2-digit',
  }).format(new Date());
}

function chatCompletionsURL(baseURL) {
  const trimmed = baseURL.replace(/\/+$/, '');
  if (trimmed.endsWith('/chat/completions')) return trimmed;
  return `${trimmed}/chat/completions`;
}

async function callOfficialChatCompletions(config, { instruction, input, maxOutputTokens, jsonMode }, fetchImpl) {
  const url = chatCompletionsURL(config.baseURL);
  const systemPrompt = [
    '你是「学伴」学习教练，善于用清晰的中文讲解任意学科知识并引导练习。',
    instruction,
  ]
    .filter(Boolean)
    .join('\n');

  const maxTokens = Math.min(Math.max(Number(maxOutputTokens) || 1500, 128), 4096);

  const sendOnce = async (useJsonFormat) => {
    const payload = {
      model: config.model,
      messages: [
        { role: 'system', content: systemPrompt },
        { role: 'user', content: input },
      ],
      temperature: 0.45,
      max_tokens: maxTokens,
    };
    if (useJsonFormat) {
      payload.response_format = { type: 'json_object' };
    }

    const controller = new AbortController();
    const timer = setTimeout(() => controller.abort(), config.timeoutMs);
    try {
      const response = await fetchImpl(url, {
        method: 'POST',
        headers: {
          'Content-Type': 'application/json',
          Authorization: `Bearer ${config.apiKey}`,
        },
        body: JSON.stringify(payload),
        signal: controller.signal,
      });
      const text = await response.text();
      let parsed = null;
      try {
        parsed = JSON.parse(text);
      } catch {
        parsed = null;
      }
      return { ok: response.ok, status: response.status, parsed };
    } finally {
      clearTimeout(timer);
    }
  };

  let result = await sendOnce(Boolean(jsonMode));
  // Some OpenAI-compatible providers reject response_format: json_object; retry once without it.
  if (!result.ok && jsonMode && result.status === 400) {
    result = await sendOnce(false);
  }

  if (!result.ok) {
    const upstreamMsg = result.parsed?.error?.message || `上游模型返回 HTTP ${result.status}`;
    throw Object.assign(new Error(`官方模型调用失败：${upstreamMsg}`), { statusCode: 502 });
  }

  const content = String(result.parsed?.choices?.[0]?.message?.content ?? '').trim();
  if (!content) {
    throw Object.assign(new Error('官方模型未返回有效文本，请重试'), { statusCode: 502 });
  }
  const totalTokens = Number(result.parsed?.usage?.total_tokens || 0);
  return { content, totalTokens: Number.isSafeInteger(totalTokens) && totalTokens > 0 ? totalTokens : 0 };
}

async function streamOfficialChatCompletions(
  config,
  { instruction, input, maxOutputTokens, jsonMode },
  fetchImpl,
  onDelta
) {
  const url = chatCompletionsURL(config.baseURL);
  const systemPrompt = [
    '你是「学伴」学习教练，善于用清晰的中文讲解任意学科知识并引导练习。',
    instruction,
  ]
    .filter(Boolean)
    .join('\n');
  const maxTokens = Math.min(Math.max(Number(maxOutputTokens) || 1500, 128), 4096);

  const openStream = async (includeUsage) => {
    const payload = {
      model: config.model,
      messages: [
        { role: 'system', content: systemPrompt },
        { role: 'user', content: input },
      ],
      temperature: 0.45,
      max_tokens: maxTokens,
      stream: true,
    };
    if (includeUsage) {
      payload.stream_options = { include_usage: true };
    }
    if (jsonMode) {
      payload.response_format = { type: 'json_object' };
    }
    const controller = new AbortController();
    const timer = setTimeout(() => controller.abort(), config.timeoutMs);
    try {
      const response = await fetchImpl(url, {
        method: 'POST',
        headers: {
          'Content-Type': 'application/json',
          Authorization: `Bearer ${config.apiKey}`,
        },
        body: JSON.stringify(payload),
        signal: controller.signal,
      });
      return { response, controller, timer };
    } catch (err) {
      clearTimeout(timer);
      throw err;
    }
  };

  let opened = await openStream(true);
  if (!opened.response.ok && opened.response.status === 400) {
    clearTimeout(opened.timer);
    opened = await openStream(false);
  }

  const { response, timer } = opened;
  try {
    if (!response.ok || !response.body) {
      const errText = await response.text().catch(() => '');
      let parsed = null;
      try {
        parsed = JSON.parse(errText);
      } catch {
        parsed = null;
      }
      const upstreamMsg = parsed?.error?.message || `上游模型返回 HTTP ${response.status}`;
      throw Object.assign(new Error(`官方模型调用失败：${upstreamMsg}`), { statusCode: 502 });
    }

    const reader = response.body.getReader();
    const decoder = new TextDecoder('utf-8');
    let buffer = '';
    let totalTokens = 0;
    let emittedAny = false;

    while (true) {
      const { value, done } = await reader.read();
      if (done) break;
      buffer += decoder.decode(value, { stream: true });
      const lines = buffer.split('\n');
      buffer = lines.pop() ?? '';

      for (const rawLine of lines) {
        const line = rawLine.trim();
        if (!line || !line.startsWith('data:')) continue;
        const dataStr = line.slice(5).trim();
        if (!dataStr || dataStr === '[DONE]') continue;
        let evt = null;
        try {
          evt = JSON.parse(dataStr);
        } catch {
          continue;
        }
        const delta = evt?.choices?.[0]?.delta?.content;
        if (typeof delta === 'string' && delta.length > 0) {
          emittedAny = true;
          onDelta(delta);
        }
        const usageTokens = Number(evt?.usage?.total_tokens || 0);
        if (Number.isSafeInteger(usageTokens) && usageTokens > 0) {
          totalTokens = usageTokens;
        }
      }
    }

    if (!emittedAny) {
      throw Object.assign(new Error('官方模型未返回有效文本，请重试'), { statusCode: 502 });
    }
    return { totalTokens };
  } finally {
    clearTimeout(timer);
  }
}

export function createApp({ db = openDatabase(), officialAI = {}, admin = {}, fetchImpl = fetch } = {}) {
  ensureAdminAccount(db, admin);
  const aiConfig = resolveOfficialAIConfig(officialAI);
  const authRateLimit = createRateLimiter({ maxRequests: 25, windowMs: 60_000 });
  const aiRateLimit = createRateLimiter({ maxRequests: 15, windowMs: 60_000 });
  const activeAIUsers = new Set();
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
      corsHeaders['Access-Control-Allow-Headers'] = 'Content-Type, Authorization, Accept-Language';
      corsHeaders['Access-Control-Allow-Methods'] = 'GET, POST, PUT, PATCH, DELETE, OPTIONS';
    }

    const replyJSON = (statusCode, payload) => sendJSON(res, statusCode, payload, corsHeaders, req);

    if (req.method === 'OPTIONS') {
      res.writeHead(204, corsHeaders);
      res.end();
      return;
    }

    const url = new URL(req.url || '/', 'http://localhost');
    const pathname = url.pathname;

    try {
      if (req.method === 'GET' && pathname === '/health') {
        replyJSON(200, { status: 'ok', service: 'studypal-api' });
        return;
      }

      // ── Auth: Register ──────────────────────────────────────────────
      if (req.method === 'POST' && pathname === '/api/v1/auth/register') {
        if (!authRateLimit(`reg:${clientIP(req)}`)) {
          replyJSON(429, { error: '请求过于频繁，请稍后再试' });
          return;
        }
        const body = await readJSONBody(req);
        if (body.agreedPolicy === false) {
          replyJSON(400, { error: '请先阅读并同意用户协议与隐私政策' });
          return;
        }
        const username = normalizeUsername(body.username);
        if (!isValidUsername(username)) {
          replyJSON(400, { error: '账号名需为 3–48 位字母、数字、下划线或邮箱' });
          return;
        }
        const password = String(body.password || '');
        if (password.length < 6) {
          replyJSON(400, { error: '密码至少需要 6 位字符' });
          return;
        }
        const existing = db.prepare('SELECT id FROM users WHERE username = ? LIMIT 1').get(username);
        if (existing) {
          replyJSON(409, { error: '该账号名已被注册，请直接登录或更换账号名' });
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
        replyJSON(201, { token: session.token, user: formatUser(userRow) });
        return;
      }

      // ── Auth: Login ─────────────────────────────────────────────────
      if (req.method === 'POST' && pathname === '/api/v1/auth/login') {
        const ip = clientIP(req);
        if (!authRateLimit(`login-ip:${ip}`)) {
          replyJSON(429, { error: '登录尝试过于频繁，请稍后再试' });
          return;
        }
        const body = await readJSONBody(req);
        const username = normalizeUsername(body.username);
        const password = String(body.password || '');
        if (!username || !password) {
          replyJSON(400, { error: '请输入账号名和密码' });
          return;
        }
        if (!authRateLimit(`login-u:${username}`)) {
          replyJSON(429, { error: '该账号登录尝试过于频繁，请稍后再试' });
          return;
        }
        const row = db.prepare('SELECT * FROM users WHERE username = ? LIMIT 1').get(username);
        if (!row || !verifyPassword(password, row.password_salt, row.password_hash)) {
          replyJSON(401, { error: '账号名或密码不正确' });
          return;
        }

        const now = Date.now();
        db.prepare('UPDATE users SET last_login_at = ? WHERE id = ?').run(now, row.id);
        row.last_login_at = now;

        const session = createSession(db, row.id);
        replyJSON(200, { token: session.token, user: formatUser(row) });
        return;
      }

      // ── Auth: Guest Session ─────────────────────────────────────────
      if (req.method === 'POST' && pathname === '/api/v1/auth/guest') {
        if (!authRateLimit(`guest:${clientIP(req)}`)) {
          replyJSON(429, { error: '请求过于频繁，请稍后再试' });
          return;
        }
        const body = await readJSONBody(req);
        if (body.agreedPolicy === false) {
          replyJSON(400, { error: '请先阅读并同意用户协议与隐私政策' });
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
        replyJSON(201, { token: session.token, user: formatUser(userRow) });
        return;
      }

      // ── Authenticated Routes ────────────────────────────────────────
      const auth = authenticateBearer(db, req.headers.authorization);
      if (!auth) {
        replyJSON(401, { error: '登录已失效，请重新登录' });
        return;
      }
      const userId = auth.user.id;

      if (req.method === 'GET' && pathname === '/api/v1/auth/me') {
        replyJSON(200, { user: auth.user });
        return;
      }

      if (req.method === 'PATCH' && pathname === '/api/v1/auth/me') {
        const body = await readJSONBody(req);
        const displayName = String(body.displayName || '').trim();
        if (!displayName || displayName.length > 48) {
          replyJSON(400, { error: '昵称需在 1–48 个字符之间' });
          return;
        }
        db.prepare('UPDATE users SET display_name = ? WHERE id = ?').run(displayName, userId);
        const updated = db.prepare('SELECT * FROM users WHERE id = ?').get(userId);
        replyJSON(200, { user: formatUser(updated) });
        return;
      }

      if (req.method === 'POST' && pathname === '/api/v1/auth/upgrade') {
        if (!auth.user.isGuest) {
          replyJSON(400, { error: '当前已是正式账号' });
          return;
        }
        const body = await readJSONBody(req);
        const username = normalizeUsername(body.username);
        if (!isValidUsername(username)) {
          replyJSON(400, { error: '账号名需为 3–48 位字母、数字、下划线或邮箱' });
          return;
        }
        const password = String(body.password || '');
        if (password.length < 6) {
          replyJSON(400, { error: '密码至少需要 6 位字符' });
          return;
        }
        const existing = db.prepare('SELECT id FROM users WHERE username = ? LIMIT 1').get(username);
        if (existing) {
          replyJSON(409, { error: '该账号名已被注册，请更换账号名' });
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
        replyJSON(200, { token: session.token, user: formatUser(updated) });
        return;
      }

      if (req.method === 'POST' && pathname === '/api/v1/auth/logout') {
        db.prepare('DELETE FROM sessions WHERE token_hash = ?').run(auth.tokenHash);
        replyJSON(200, { ok: true });
        return;
      }

      if (req.method === 'DELETE' && pathname === '/api/v1/auth/me') {
        db.prepare('DELETE FROM ai_usage WHERE scope = ?').run(userId);
        db.prepare('DELETE FROM users WHERE id = ?').run(userId);
        replyJSON(200, { ok: true });
        return;
      }

      // ── Official AI Proxy & Daily Trial Quota (aligned with Wayfinder) ─
      if (req.method === 'GET' && pathname === '/api/v1/ai/status') {
        const today = currentUsageDate();
        sendJSON(res, 200, computeAIStatus(db, aiConfig, auth.user, today), corsHeaders);
        return;
      }

      if (req.method === 'POST' && (pathname === '/api/v1/ai/chat' || pathname === '/api/v1/ai/chat/stream')) {
        if (!aiConfig.available) {
          sendJSON(
            res,
            503,
            { error: '官方试用模型暂未在服务端配置，请切换到端侧模型或自定义模型。' },
            corsHeaders
          );
          return;
        }
        const isAdmin = auth.user.role === 'admin';
        if (!isAdmin && !aiRateLimit(`ai:${userId}`)) {
          replyJSON(429, { error: '请求过于频繁，请稍后再试。' });
          return;
        }
        if (activeAIUsers.has(userId) || activeAIUsers.size >= aiConfig.concurrency) {
          replyJSON(429, { error: 'AI 服务当前并发繁忙或上一条请求尚未完成，请稍候再试。' });
          return;
        }

        const today = currentUsageDate();
        const statusBefore = computeAIStatus(db, aiConfig, auth.user, today);
        if (!isAdmin && (statusBefore.remainingToday ?? 0) <= 0) {
          const hint = auth.user.isGuest
            ? `访客今日免费试用额度（${statusBefore.dailyLimit} 次）已用完，升级正式账号可享每日 ${aiConfig.dailyLimitUser} 次，或切换到端侧/自定义模型。`
            : `今日官方模型免费额度已用完（个人上限 ${statusBefore.dailyLimit} 次/天），明日零点重置，也可切换到端侧模型或自定义模型继续学习。`;
          sendJSON(
            res,
            429,
            {
              error: hint,
              code: 'QUOTA_EXCEEDED',
              usage: {
                dailyLimit: statusBefore.dailyLimit,
                usedToday: statusBefore.usedToday,
                remainingToday: 0,
                unlimited: false,
              },
            },
            corsHeaders
          );
          return;
        }

        const body = await readJSONBody(req);
        const instruction = String(body.instruction || '').trim();
        const input = String(body.input || '').trim();
        if (!input || input.length > 20_000 || instruction.length > 10_000) {
          replyJSON(400, { error: '输入内容为空或超出长度限制（最多 20,000 字符）。' });
          return;
        }

        const wantsStream = pathname === '/api/v1/ai/chat/stream' || Boolean(body.stream);

        // Synchronously reserve concurrency + request count before calling upstream
        // (aligned with Wayfinder: prevents concurrent bursts & upstream retry abuse;
        // admins do not consume global '*' public quota).
        activeAIUsers.add(userId);
        const now = Date.now();
        const upsertCount = db.prepare(`
          INSERT INTO ai_usage (usage_date, scope, request_count, token_count, updated_at)
          VALUES (?, ?, 1, 0, ?)
          ON CONFLICT(usage_date, scope) DO UPDATE SET
            request_count = request_count + 1,
            updated_at = excluded.updated_at
        `);
        upsertCount.run(today, userId, now);
        if (!isAdmin) {
          upsertCount.run(today, '*', now);
        }

        if (wantsStream) {
          res.writeHead(200, {
            'Content-Type': 'text/event-stream; charset=utf-8',
            'Cache-Control': 'no-store',
            Connection: 'keep-alive',
            'X-Accel-Buffering': 'no',
            ...corsHeaders,
          });
          const writeEvent = (obj) => {
            if (!res.writableEnded) {
              res.write(`data: ${JSON.stringify(obj)}\n\n`);
            }
          };

          let totalTokens = 0;
          try {
            const result = await streamOfficialChatCompletions(
              aiConfig,
              {
                instruction,
                input,
                maxOutputTokens: body.maxOutputTokens,
                jsonMode: Boolean(body.jsonMode),
              },
              fetchImpl,
              (delta) => writeEvent({ delta })
            );
            totalTokens = result.totalTokens;
          } catch (err) {
            const msg =
              err?.name === 'AbortError'
                ? '官方模型响应超时，请稍后重试。'
                : err?.message || '官方模型调用失败，请稍后重试。';
            writeEvent({ error: localizeServerError(msg, isEnglishRequest(req)) });
            res.end();
            return;
          } finally {
            activeAIUsers.delete(userId);
          }

          if (totalTokens > 0) {
            const addTokens = db.prepare(
              'UPDATE ai_usage SET token_count = token_count + ?, updated_at = ? WHERE usage_date = ? AND scope = ?'
            );
            const ts = Date.now();
            addTokens.run(totalTokens, ts, today, userId);
            if (!isAdmin) {
              addTokens.run(totalTokens, ts, today, '*');
            }
          }

          const statusAfter = computeAIStatus(db, aiConfig, auth.user, today);
          writeEvent({
            done: true,
            modelName: aiConfig.displayName,
            usage: {
              dailyLimit: statusAfter.dailyLimit,
              usedToday: statusAfter.usedToday,
              remainingToday: statusAfter.remainingToday,
              unlimited: statusAfter.unlimited,
            },
          });
          res.end();
          return;
        }

        let aiResult;
        try {
          aiResult = await callOfficialChatCompletions(
            aiConfig,
            {
              instruction,
              input,
              maxOutputTokens: body.maxOutputTokens,
              jsonMode: Boolean(body.jsonMode),
            },
            fetchImpl
          );
        } catch (err) {
          const status = err?.name === 'AbortError' ? 504 : err?.statusCode || 502;
          const msg =
            err?.name === 'AbortError'
              ? '官方模型响应超时，请稍后重试。'
              : err?.message || '官方模型调用失败，请稍后重试。';
          replyJSON(status, { error: msg });
          return;
        } finally {
          activeAIUsers.delete(userId);
        }

        if (aiResult.totalTokens > 0) {
          const addTokens = db.prepare(
            'UPDATE ai_usage SET token_count = token_count + ?, updated_at = ? WHERE usage_date = ? AND scope = ?'
          );
          const ts = Date.now();
          addTokens.run(aiResult.totalTokens, ts, today, userId);
          if (!isAdmin) {
            addTokens.run(aiResult.totalTokens, ts, today, '*');
          }
        }

        const statusAfter = computeAIStatus(db, aiConfig, auth.user, today);
        sendJSON(
          res,
          200,
          {
            content: aiResult.content,
            modelName: aiConfig.displayName,
            usage: {
              dailyLimit: statusAfter.dailyLimit,
              usedToday: statusAfter.usedToday,
              remainingToday: statusAfter.remainingToday,
              unlimited: statusAfter.unlimited,
            },
          },
          corsHeaders
        );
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

        replyJSON(200, { packs, progress, documents });
        return;
      }

      if (pathname.startsWith('/api/v1/sync/packs/')) {
        const packId = decodeURIComponent(pathname.slice('/api/v1/sync/packs/'.length));
        if (!packId) {
          replyJSON(400, { error: '缺少 pack id' });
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
          replyJSON(200, { ok: true });
          return;
        }
        if (req.method === 'DELETE') {
          db.prepare('DELETE FROM study_packs WHERE owner_id = ? AND id = ?').run(userId, packId);
          db.prepare('DELETE FROM study_progress WHERE owner_id = ? AND pack_id = ?').run(userId, packId);
          db.prepare('DELETE FROM study_documents WHERE owner_id = ? AND pack_id = ?').run(userId, packId);
          replyJSON(200, { ok: true });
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
        replyJSON(200, { ok: true });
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
          replyJSON(200, { ok: true });
          return;
        }
        if (req.method === 'DELETE') {
          db.prepare('DELETE FROM study_documents WHERE owner_id = ? AND id = ?').run(userId, docId);
          replyJSON(200, { ok: true });
          return;
        }
      }

      replyJSON(404, { error: 'Not Found' });
    } catch (err) {
      const code = err?.statusCode || 500;
      const msg = code < 500 ? err.message : '服务器内部错误';
      replyJSON(code, { error: msg });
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
