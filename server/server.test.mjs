import test from 'node:test';
import assert from 'node:assert/strict';
import { openDatabase } from './db.mjs';
import { createApp } from './index.mjs';

async function startTestServer() {
  const db = openDatabase(':memory:');
  const { server } = createApp({ db });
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
