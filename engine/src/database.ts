import { DatabaseSync } from 'node:sqlite';
import { mkdirSync } from 'node:fs';
import path from 'node:path';

export function openDatabase(filename: string) {
  if (filename !== ':memory:') mkdirSync(path.dirname(filename), { recursive:true });
  const db = new DatabaseSync(filename);
  db.exec("PRAGMA busy_timeout = 5000");
  const version = Number(db.prepare('PRAGMA user_version').get()?.user_version ?? 0);
  if (version < 1) {
    db.exec(`
      BEGIN;
      CREATE TABLE users (id INTEGER PRIMARY KEY, preferences TEXT NOT NULL DEFAULT '{}');
      CREATE TABLE projects (path TEXT PRIMARY KEY, opened_at TEXT NOT NULL);
      CREATE TABLE conversations (id INTEGER PRIMARY KEY, title TEXT NOT NULL, updated_at TEXT NOT NULL);
      CREATE TABLE messages (id INTEGER PRIMARY KEY, conversation_id INTEGER NOT NULL, role TEXT NOT NULL, content TEXT NOT NULL);
      CREATE TABLE ai_providers (name TEXT PRIMARY KEY, settings TEXT NOT NULL);
      CREATE TABLE model_settings (name TEXT PRIMARY KEY, settings TEXT NOT NULL);
      CREATE TABLE agent_sessions (id INTEGER PRIMARY KEY, task TEXT, status TEXT, created_at TEXT);
      CREATE TABLE agent_actions (id INTEGER PRIMARY KEY, session_id INTEGER, action TEXT, result TEXT);
      CREATE TABLE workspace_settings (name TEXT PRIMARY KEY, value TEXT NOT NULL);
      CREATE TABLE recent_files (path TEXT PRIMARY KEY, opened_at TEXT NOT NULL);
      CREATE TABLE indexed_files (path TEXT PRIMARY KEY, modified_at TEXT, content TEXT);
      CREATE VIRTUAL TABLE indexed_files_fts USING fts5(path, content);
      PRAGMA user_version = 1;
      COMMIT;
    `);
  }
  return db;
}
export function saveState(db: DatabaseSync, state: any) {
  const { messages = [], recent = [], ...settings } = state;
  db.exec('BEGIN');
  try {
    db.prepare('INSERT OR REPLACE INTO users(id, preferences) VALUES(1, ?)').run(JSON.stringify(settings));
    db.prepare('INSERT OR REPLACE INTO conversations(id, title, updated_at) VALUES(1, ?, ?)').run('Workspace chat', new Date().toISOString());
    db.exec('DELETE FROM messages WHERE conversation_id = 1; DELETE FROM projects;');
    const addMessage = db.prepare('INSERT INTO messages(conversation_id, role, content) VALUES(1, ?, ?)');
    for (const m of messages) addMessage.run(String(m.role), String(m.content));
    const addProject = db.prepare('INSERT OR REPLACE INTO projects(path, opened_at) VALUES(?, ?)');
    for (const p of recent) addProject.run(String(p), new Date().toISOString());
    db.exec('COMMIT');
  } catch (e) { db.exec('ROLLBACK'); throw e; }
}
export function loadState(db: DatabaseSync) {
  const row = db.prepare('SELECT preferences FROM users WHERE id = 1').get();
  if (!row) return null;
  const settings = JSON.parse(String(row.preferences));
  const messages = db.prepare('SELECT role, content FROM messages WHERE conversation_id = 1 ORDER BY id').all();
  const recent = db.prepare('SELECT path FROM projects ORDER BY opened_at DESC').all().map(r => String(r.path));
  return { ...settings, messages, recent };
}

