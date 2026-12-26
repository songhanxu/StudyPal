import test from 'node:test';
import assert from 'node:assert/strict';
import { openDatabase } from './db.mjs';
import { createApp } from './index.mjs';

async function startTestServer(options = {}) {
  const db = openDatabase(':memory:');
  const { server } = createApp({ db, ...options });
  await new Promise((resolve) => server.listen(0, '127.0.0.1', resolve));
  const { port } = server.address();
  const baseURL = `http://127.0.0.1:${port}`;
  return {
    baseURL,
    close: () => new Promise((resolve) => server.close(resolve)),
  };
}

async function req(baseURL, path, { method = 'GET', token, body } = {}) {
  const headers = {};
  if (body !== undefined) headers['Content-Type'] = 'application/json';
  if (token) headers.Authorization = `Bearer ${token}`;
  const res = await fetch(`${baseURL}${path}`, {
    method,
    headers,
    body: body !== undefined ? JSON.stringify(body) : undefined,
  });
  const json = await res.json().catch(() => ({}));
  return { status: res.status, json };
}

test('server auth: register, duplicate reject, wrong password reject, login, logout', async () => {
  const srv = await startTestServer();
  try {
    const reg = await req(srv.baseURL, '/api/v1/auth/register', {
      method: 'POST',
      body: { username: 'alice', displayName: 'Alice', password: 'password123', agreedPolicy: true },
    });
    assert.equal(reg.status, 201);
    assert.ok(reg.json.token);
    assert.equal(reg.json.user.username, 'alice');
    assert.equal(reg.json.user.isGuest, false);

    // Duplicate username rejected
    const dup = await req(srv.baseURL, '/api/v1/auth/register', {
      method: 'POST',
      body: { username: 'Alice', password: 'password123', agreedPolicy: true },
    });
    assert.equal(dup.status, 409);

    // Wrong password rejected
    const bad = await req(srv.baseURL, '/api/v1/auth/login', {
      method: 'POST',
      body: { username: 'alice', password: 'wrongpassword' },
    });
    assert.equal(bad.status, 401);

    // Correct password succeeds
    const login = await req(srv.baseURL, '/api/v1/auth/login', {
      method: 'POST',
      body: { username: 'alice', password: 'password123' },
    });
    assert.equal(login.status, 200);
    assert.ok(login.json.token);

    // Logout revokes token
    const out = await req(srv.baseURL, '/api/v1/auth/logout', { method: 'POST', token: login.json.token });
    assert.equal(out.status, 200);
    const afterOut = await req(srv.baseURL, '/api/v1/auth/me', { token: login.json.token });
    assert.equal(afterOut.status, 401);
  } finally {
    await srv.close();
  }
});

test('server isolation: guest upgrade preserves data, users cannot see each other, delete cascades', async () => {
  const srv = await startTestServer();
  try {
    const guest = await req(srv.baseURL, '/api/v1/auth/guest', { method: 'POST', body: { agreedPolicy: true } });
    assert.equal(guest.status, 201);
    const guestToken = guest.json.token;

    // Guest saves a custom pack and progress
    const putPack = await req(srv.baseURL, '/api/v1/sync/packs/pack-os', {
      method: 'PUT',
      token: guestToken,
      body: { title: '操作系统', subtitle: '408', mode: 'exam', icon: 'cpu', payloadJSON: '{}' },
    });
    assert.equal(putPack.status, 200);

    const putProg = await req(srv.baseURL, '/api/v1/sync/progress/pack-os', {
      method: 'PUT',
      token: guestToken,
      body: { progressJSON: '{"lessons":["course.1"]}' },
    });
    assert.equal(putProg.status, 200);

    // Upgrade guest -> full account; old token revoked, data preserved
    const up = await req(srv.baseURL, '/api/v1/auth/upgrade', {
      method: 'POST',
      token: guestToken,
      body: { username: 'bob', displayName: 'Bob', password: 'secret123' },
    });
    assert.equal(up.status, 200);
    assert.equal(up.json.user.isGuest, false);
    const bobToken = up.json.token;

    const oldTokenCheck = await req(srv.baseURL, '/api/v1/auth/me', { token: guestToken });
    assert.equal(oldTokenCheck.status, 401);

    const bobSnap = await req(srv.baseURL, '/api/v1/sync/snapshot', { token: bobToken });
    assert.equal(bobSnap.status, 200);
    assert.equal(bobSnap.json.packs.length, 1);
    assert.equal(bobSnap.json.packs[0].title, '操作系统');
    assert.equal(bobSnap.json.progress.length, 1);

    // Second user Carol has completely isolated empty snapshot
    const carol = await req(srv.baseURL, '/api/v1/auth/register', {
      method: 'POST',
      body: { username: 'carol', password: 'password123', agreedPolicy: true },
    });
    const carolSnap = await req(srv.baseURL, '/api/v1/sync/snapshot', { token: carol.json.token });
    assert.equal(carolSnap.status, 200);
    assert.equal(carolSnap.json.packs.length, 0);
    assert.equal(carolSnap.json.progress.length, 0);

    // Delete Bob's account cascades everything
    const del = await req(srv.baseURL, '/api/v1/auth/me', { method: 'DELETE', token: bobToken });
    assert.equal(del.status, 200);
    const relogin = await req(srv.baseURL, '/api/v1/auth/login', {
      method: 'POST',
      body: { username: 'bob', password: 'secret123' },
    });
    assert.equal(relogin.status, 401);
  } finally {
    await srv.close();
  }
});

test('server official AI: status, chat proxy, daily quota for guest vs registered user, unconfigured 503', async () => {
  // 1. Unconfigured official AI returns available: false and 503 on chat
  const unconfigured = await startTestServer({
    officialAI: { baseURL: '', apiKey: '', model: '' },
  });
  try {
    const guest = await req(unconfigured.baseURL, '/api/v1/auth/guest', {
      method: 'POST',
      body: { agreedPolicy: true },
    });
    const status = await req(unconfigured.baseURL, '/api/v1/ai/status', { token: guest.json.token });
    assert.equal(status.status, 200);
    assert.equal(status.json.available, false);
    assert.equal(status.json.dailyLimit, 5);
    assert.equal(status.json.remainingToday, 5);

    const chat = await req(unconfigured.baseURL, '/api/v1/ai/chat', {
      method: 'POST',
      token: guest.json.token,
      body: { instruction: '请解释进程', input: '什么是进程' },
    });
    assert.equal(chat.status, 503);
  } finally {
    await unconfigured.close();
  }

  // 2. Configured official AI proxies OpenAI-compatible payload and enforces daily quota
  let upstreamCalls = 0;
  let lastUpstreamBody = null;
  const mockFetch = async (_url, init) => {
    upstreamCalls += 1;
    lastUpstreamBody = JSON.parse(init.body);
    return new Response(
      JSON.stringify({
        choices: [{ message: { content: '{"answer":"进程是资源分配的基本单位","followUp":"线程与进程有何区别？"}' } }],
      }),
      { status: 200, headers: { 'Content-Type': 'application/json' } }
    );
  };

  const srv = await startTestServer({
    officialAI: {
      baseURL: 'https://api.example.com/v1',
      apiKey: 'sk-test-secret',
      model: 'deepseek-chat',
      displayName: 'DeepSeek-V3（官方试用）',
      dailyLimitUser: 3,
      dailyLimitGuest: 2,
    },
    fetchImpl: mockFetch,
  });

  try {
    const guest = await req(srv.baseURL, '/api/v1/auth/guest', {
      method: 'POST',
      body: { agreedPolicy: true },
    });
    const guestToken = guest.json.token;

    const st0 = await req(srv.baseURL, '/api/v1/ai/status', { token: guestToken });
    assert.equal(st0.status, 200);
    assert.equal(st0.json.available, true);
    assert.equal(st0.json.modelName, 'DeepSeek-V3（官方试用）');
    assert.equal(st0.json.dailyLimit, 2);
    assert.equal(st0.json.remainingToday, 2);

    // First call succeeds & requests json_object
    const c1 = await req(srv.baseURL, '/api/v1/ai/chat', {
      method: 'POST',
      token: guestToken,
      body: { instruction: '点评回答', input: '进程是什么', maxOutputTokens: 800, jsonMode: true },
    });
    assert.equal(c1.status, 200);
    assert.equal(c1.json.usage.usedToday, 1);
    assert.equal(c1.json.usage.remainingToday, 1);
    assert.equal(lastUpstreamBody.response_format?.type, 'json_object');

    // Second call uses last guest quota
    const c2 = await req(srv.baseURL, '/api/v1/ai/chat', {
      method: 'POST',
      token: guestToken,
      body: { instruction: '讲解知识点', input: 'TCP 三次握手' },
    });
    assert.equal(c2.status, 200);
    assert.equal(c2.json.usage.remainingToday, 0);

    // Third call hits guest daily quota (429) without calling upstream
    const c3 = await req(srv.baseURL, '/api/v1/ai/chat', {
      method: 'POST',
      token: guestToken,
      body: { instruction: '讲解知识点', input: 'HTTP/2' },
    });
    assert.equal(c3.status, 429);
    assert.equal(c3.json.code, 'QUOTA_EXCEEDED');
    assert.equal(upstreamCalls, 2);

    // Upgrading guest to full account raises daily limit from 2 -> 3, granting 1 more call today
    const up = await req(srv.baseURL, '/api/v1/auth/upgrade', {
      method: 'POST',
      token: guestToken,
      body: { username: 'dana', displayName: 'Dana', password: 'password123' },
    });
    assert.equal(up.status, 200);
    const danaToken = up.json.token;

    const stUp = await req(srv.baseURL, '/api/v1/ai/status', { token: danaToken });
    assert.equal(stUp.json.dailyLimit, 3);
    assert.equal(stUp.json.usedToday, 2);
    assert.equal(stUp.json.remainingToday, 1);

    const c4 = await req(srv.baseURL, '/api/v1/ai/chat', {
      method: 'POST',
      token: danaToken,
      body: { instruction: '讲解知识点', input: '虚拟内存' },
    });
    assert.equal(c4.status, 200);
    assert.equal(c4.json.usage.remainingToday, 0);
  } finally {
    await srv.close();
  }
});

test('server admin role & global token/request budget (aligned with Wayfinder)', async () => {
  const mockFetch = async () =>
    new Response(
      JSON.stringify({
        choices: [{ message: { content: '测试回复' } }],
        usage: { total_tokens: 60 },
      }),
      { status: 200, headers: { 'Content-Type': 'application/json' } }
    );

  const srv = await startTestServer({
    admin: { username: 'boss', password: 'adminpassword123' },
    officialAI: {
      baseURL: 'https://api.example.com/v1',
      apiKey: 'sk-test-secret',
      model: 'deepseek-chat',
      dailyLimitUser: 10,
      dailyLimitGuest: 5,
      dailyLimitTotal: 10,
      dailyTokenBudget: 100, // Low token budget to test global cap
    },
    fetchImpl: mockFetch,
  });

  try {
    // Admin can log in with bootstrapped credentials and has role='admin' + unlimited AI
    const adminLogin = await req(srv.baseURL, '/api/v1/auth/login', {
      method: 'POST',
      body: { username: 'boss', password: 'adminpassword123' },
    });
    assert.equal(adminLogin.status, 200);
    assert.equal(adminLogin.json.user.role, 'admin');
    const adminToken = adminLogin.json.token;

    const adminStatus = await req(srv.baseURL, '/api/v1/ai/status', { token: adminToken });
    assert.equal(adminStatus.status, 200);
    assert.equal(adminStatus.json.unlimited, true);
    assert.equal(adminStatus.json.remainingToday, null);

    // Admin makes 3 calls (180 tokens > 100 global budget) — all succeed and do NOT exhaust global public budget
    for (let i = 0; i < 3; i += 1) {
      const r = await req(srv.baseURL, '/api/v1/ai/chat', {
        method: 'POST',
        token: adminToken,
        body: { instruction: '讲解', input: `管理员问题 ${i}` },
      });
      assert.equal(r.status, 200);
      assert.equal(r.json.usage.unlimited, true);
      assert.equal(r.json.usage.remainingToday, null);
    }

    // Normal user still has full public quota (admin calls did not eat '*' quota)
    const reg = await req(srv.baseURL, '/api/v1/auth/register', {
      method: 'POST',
      body: { username: 'eva', password: 'password123', agreedPolicy: true },
    });
    assert.equal(reg.status, 201);
    assert.equal(reg.json.user.role, 'user');
    const evaToken = reg.json.token;

    // 1st call: 60 tokens (< 100)
    const e1 = await req(srv.baseURL, '/api/v1/ai/chat', {
      method: 'POST',
      token: evaToken,
      body: { instruction: '讲解', input: '普通用户问题 1' },
    });
    assert.equal(e1.status, 200);

    // 2nd call: 120 tokens (>= 100 global budget) -> succeeds, then global token budget hits cap
    const e2 = await req(srv.baseURL, '/api/v1/ai/chat', {
      method: 'POST',
      token: evaToken,
      body: { instruction: '讲解', input: '普通用户问题 2' },
    });
    assert.equal(e2.status, 200);
    assert.equal(e2.json.usage.remainingToday, 0);

    // 3rd call for normal user blocked by global token budget
    const e3 = await req(srv.baseURL, '/api/v1/ai/chat', {
      method: 'POST',
      token: evaToken,
      body: { instruction: '讲解', input: '普通用户问题 3' },
    });
    assert.equal(e3.status, 429);

    // Admin is STILL unaffected even when global public token budget is exhausted
    const adminAfter = await req(srv.baseURL, '/api/v1/ai/chat', {
      method: 'POST',
      token: adminToken,
      body: { instruction: '讲解', input: '管理员继续提问' },
    });
    assert.equal(adminAfter.status, 200);
  } finally {
    await srv.close();
  }
});

test('server official AI SSE streaming: forwards deltas, records usage, releases concurrency', async () => {
  const mockStreamFetch = async () => {
    const encoder = new TextEncoder();
    const stream = new ReadableStream({
      start(controller) {
        controller.enqueue(encoder.encode('data: {"choices":[{"delta":{"content":"你好，"}}]}\n\n'));
        controller.enqueue(encoder.encode('data: {"choices":[{"delta":{"content":"学伴！"}}]}\n\n'));
        controller.enqueue(encoder.encode('data: {"choices":[],"usage":{"total_tokens":42}}\n\n'));
        controller.enqueue(encoder.encode('data: [DONE]\n\n'));
        controller.close();
      },
    });
    return new Response(stream, {
      status: 200,
      headers: { 'Content-Type': 'text/event-stream' },
    });
  };

  const srv = await startTestServer({
    officialAI: {
      baseURL: 'https://api.example.com/v1',
      apiKey: 'sk-test-secret',
      model: 'deepseek-chat',
      displayName: '流式官方模型',
      dailyLimitUser: 5,
    },
    fetchImpl: mockStreamFetch,
  });

  try {
    const reg = await req(srv.baseURL, '/api/v1/auth/register', {
      method: 'POST',
      body: { username: 'streamuser', password: 'password123', agreedPolicy: true },
    });
    const token = reg.json.token;

    const res = await fetch(`${srv.baseURL}/api/v1/ai/chat/stream`, {
      method: 'POST',
      headers: {
        'Content-Type': 'application/json',
        Authorization: `Bearer ${token}`,
      },
      body: JSON.stringify({ instruction: '打招呼', input: '你好' }),
    });
    assert.equal(res.status, 200);
    const bodyText = await res.text();
    const events = bodyText
      .split('\n\n')
      .map((block) => block.trim())
      .filter((b) => b.startsWith('data:'))
      .map((b) => JSON.parse(b.slice(5).trim()));

    const text = events.filter((e) => e.delta).map((e) => e.delta).join('');
    assert.equal(text, '你好，学伴！');
    const doneEvt = events.find((e) => e.done);
    assert.ok(doneEvt);
    assert.equal(doneEvt.usage.usedToday, 1);
    assert.equal(doneEvt.usage.remainingToday, 4);
  } finally {
    await srv.close();
  }
});

test('server i18n: Accept-Language en returns localized English error messages', async () => {
  const srv = await startTestServer({
    officialAI: { baseURL: '', apiKey: '', model: '' },
  });
  try {
    const res = await fetch(`${srv.baseURL}/api/v1/auth/login`, {
      method: 'POST',
      headers: {
        'Content-Type': 'application/json',
        'Accept-Language': 'en-US,en;q=0.9',
      },
      body: JSON.stringify({ username: 'nobody', password: 'wrong' }),
    });
    assert.equal(res.status, 401);
    const json = await res.json();
    assert.equal(json.error, 'Incorrect username or password.');
  } finally {
    await srv.close();
  }
});
