import { readdir, readFile, stat } from 'node:fs/promises';
import path from 'node:path';
import type { DatabaseSync } from 'node:sqlite';
import { parseRules, ignored, type Rule } from './ignore_rules.ts';

export type Hit = { path:string; relative:string; line:number; preview:string };
export type SearchMode = 'text' | 'symbols' | 'fulltext';

function inside(root: string, file: string) {
  const prefix = path.resolve(root) + path.sep;
  return (process.platform === 'win32' ? file.toLowerCase() : file)
    .startsWith(process.platform === 'win32' ? prefix.toLowerCase() : prefix);
}

export async function indexProject(db: DatabaseSync, root: string) {
  const seen = new Set<string>();
  const get = db.prepare('SELECT modified_at FROM indexed_files WHERE path = ?');
  const put = db.prepare('INSERT OR REPLACE INTO indexed_files(path, modified_at, content) VALUES(?, ?, ?)');
  const removeFts = db.prepare('DELETE FROM indexed_files_fts WHERE path = ?');
  const addFts = db.prepare('INSERT INTO indexed_files_fts(path, content) VALUES(?, ?)');
  async function visit(dir:string, relative:string, inherited:Rule[]) {
    let rules = inherited;
    try { rules = [...rules, ...parseRules(await readFile(path.join(dir,'.gitignore'),'utf8'),relative)]; } catch {}
    let entries;
    try { entries = await readdir(dir,{withFileTypes:true}); } catch { return; }
    for (const entry of entries) {
      if (seen.size >= 10000) return;
      if (['.git','node_modules','build','.dart_tool'].includes(entry.name)) continue;
      const rel = relative ? relative + '/' + entry.name : entry.name;
      if (ignored(rel,entry.isDirectory(),rules)) continue;
      const file = path.join(dir,entry.name);
      if (entry.isDirectory()) { await visit(file,rel,rules); continue; }
      if (!entry.isFile()) continue;
      try {
        const info = await stat(file);
        if (info.size > 250000) continue;
        const stamp = info.mtimeMs + ':' + info.size;
        seen.add(file);
        if (get.get(file)?.modified_at === stamp) continue;
        const content = await readFile(file,'utf8');
        if (content.includes('\0')) { seen.delete(file); continue; }
        db.exec('BEGIN');
        try {
          put.run(file,stamp,content); removeFts.run(file); addFts.run(file,content); db.exec('COMMIT');
        } catch (e) { db.exec('ROLLBACK'); throw e; }
      } catch {}
    }
  }
  await visit(path.resolve(root),'',[]);
  const remove = db.prepare('DELETE FROM indexed_files WHERE path = ?');
  for (const row of db.prepare('SELECT path FROM indexed_files').all()) {
    const file = String(row.path);
    if (inside(root,file) && !seen.has(file)) {
      db.exec('BEGIN');
      try { remove.run(file); removeFts.run(file); db.exec('COMMIT'); }
      catch (e) { db.exec('ROLLBACK'); throw e; }
    }
  }
  return seen.size;
}

export function searchIndex(db: DatabaseSync, root:string, query:string, mode:SearchMode):Hit[] {
  const needle = query.trim().toLowerCase();
  if (!needle) return [];
  let rows;
  if (mode === 'fulltext') {
    const phrase = '"' + query.trim().replaceAll('"','""') + '"';
    rows = db.prepare('SELECT path, content FROM indexed_files_fts WHERE indexed_files_fts MATCH ?').all(phrase);
  } else {
    rows = db.prepare('SELECT path, content FROM indexed_files').all();
  }
  const hits:Hit[] = [];
  const declaration = /\b(?:class|interface|enum|mixin|typedef|def|function|fn|struct|trait|type|func)\s+([\w$]+)/g;
  const method = /^\s*(?:(?:public|private|static|async|export|final|override|abstract)\s+)*(?:[\w<>?,.]+\s+)?([A-Za-z_$][\w$]*)\s*\([^;]*\)\s*(?:\{|=>|async\b)/;
  for (const row of rows) {
    const file = String(row.path);
    if (!inside(root,file)) continue;
    const content = String(row.content ?? '');
    const lines = content.split(/\r?\n/);
    let line = -1;
    if (mode === 'symbols') {
      line = lines.findIndex(s => {
        declaration.lastIndex = 0;
        const names = [...s.matchAll(declaration)].map(m => m[1]);
        const match = method.exec(s);
        if (match) names.push(match[1]);
        return names.some(n => n.toLowerCase().includes(needle));
      });
    } else {
      line = lines.findIndex(s => s.toLowerCase().includes(needle));
      if (line < 0 && mode === 'text' && path.basename(file).toLowerCase().includes(needle)) line = 0;
      if (line < 0 && mode === 'fulltext') line = 0;
    }
    if (line >= 0) hits.push({path:file,relative:path.relative(root,file),line:line+1,preview:(lines[line] ?? '').trim().slice(0,180)});
    if (hits.length >= 150) break;
  }
  return hits;
}

