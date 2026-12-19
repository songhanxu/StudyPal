import fs from 'node:fs';
import path from 'node:path';
import { DatabaseSync } from 'node:sqlite';

export function openDatabase(dbPath = process.env.DB_FILE || path.resolve('data/studypal.db')) {
  if (dbPath !== ':memory:') {
    fs.mkdirSync(path.dirname(dbPath), { recursive: true });
  }
  const db = new DatabaseSync(dbPath);
  db.exec('PRAGMA journal_mode = WAL;');
  db.exec('PRAGMA foreign_keys = ON;');

  db.exec(`
    CREATE TABLE IF NOT EXISTS users (
      id TEXT PRIMARY KEY,
      username TEXT UNIQUE,
      display_name TEXT NOT NULL,
      email TEXT,
      password_salt TEXT NOT NULL,
      password_hash TEXT NOT NULL,
      is_guest INTEGER NOT NULL DEFAULT 0,
      role TEXT NOT NULL DEFAULT 'user',
      agreed_policy_version TEXT NOT NULL DEFAULT '1.0',
      created_at INTEGER NOT NULL,
      last_login_at INTEGER NOT NULL
    );

    CREATE TABLE IF NOT EXISTS sessions (
      token_hash TEXT PRIMARY KEY,
      user_id TEXT NOT NULL,
      expires_at INTEGER NOT NULL,
      created_at INTEGER NOT NULL,
      FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE CASCADE
    );

    CREATE TABLE IF NOT EXISTS study_packs (
      owner_id TEXT NOT NULL,
      id TEXT NOT NULL,
      title TEXT NOT NULL,
      subtitle TEXT NOT NULL,
      mode TEXT NOT NULL,
      icon TEXT NOT NULL,
      is_builtin_trial INTEGER NOT NULL DEFAULT 0,
      is_hidden INTEGER NOT NULL DEFAULT 0,
      payload_json TEXT NOT NULL,
      created_at INTEGER NOT NULL,
      updated_at INTEGER NOT NULL,
      PRIMARY KEY (owner_id, id),
      FOREIGN KEY (owner_id) REFERENCES users(id) ON DELETE CASCADE
    );

    CREATE TABLE IF NOT EXISTS study_progress (
      owner_id TEXT NOT NULL,
      pack_id TEXT NOT NULL,
      progress_json TEXT NOT NULL,
      updated_at INTEGER NOT NULL,
      PRIMARY KEY (owner_id, pack_id),
      FOREIGN KEY (owner_id) REFERENCES users(id) ON DELETE CASCADE
    );

    CREATE TABLE IF NOT EXISTS study_documents (
      id TEXT PRIMARY KEY,
      owner_id TEXT NOT NULL,
      pack_id TEXT NOT NULL,
      title TEXT NOT NULL,
      filename TEXT NOT NULL,
      content TEXT NOT NULL,
      created_at INTEGER NOT NULL,
      FOREIGN KEY (owner_id) REFERENCES users(id) ON DELETE CASCADE
    );

    CREATE TABLE IF NOT EXISTS ai_usage (
      usage_date TEXT NOT NULL,
      scope TEXT NOT NULL,
      request_count INTEGER NOT NULL DEFAULT 0,
      token_count INTEGER NOT NULL DEFAULT 0,
      updated_at INTEGER NOT NULL,
      PRIMARY KEY (usage_date, scope)
    );

    CREATE INDEX IF NOT EXISTS idx_sessions_user ON sessions(user_id);
    CREATE INDEX IF NOT EXISTS idx_packs_owner ON study_packs(owner_id);
    CREATE INDEX IF NOT EXISTS idx_docs_owner_pack ON study_documents(owner_id, pack_id);
    CREATE INDEX IF NOT EXISTS idx_ai_usage_date ON ai_usage(usage_date);
  `);

  // Smooth migration for existing databases created before role / scoped ai_usage existed
  const userCols = new Set(db.prepare('PRAGMA table_info(users)').all().map((c) => c.name));
  if (!userCols.has('role')) {
    db.exec("ALTER TABLE users ADD COLUMN role TEXT NOT NULL DEFAULT 'user';");
  }

  const usageCols = new Set(db.prepare('PRAGMA table_info(ai_usage)').all().map((c) => c.name));
  if (!usageCols.has('scope') || !usageCols.has('token_count')) {
    db.exec(`
      DROP TABLE IF EXISTS ai_usage;
      CREATE TABLE ai_usage (
        usage_date TEXT NOT NULL,
        scope TEXT NOT NULL,
        request_count INTEGER NOT NULL DEFAULT 0,
        token_count INTEGER NOT NULL DEFAULT 0,
        updated_at INTEGER NOT NULL,
        PRIMARY KEY (usage_date, scope)
      );
      CREATE INDEX IF NOT EXISTS idx_ai_usage_date ON ai_usage(usage_date);
    `);
  }

  return db;
}
