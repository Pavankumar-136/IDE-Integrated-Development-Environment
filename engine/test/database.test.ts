import test from 'node:test';
import assert from 'node:assert/strict';
import { rmSync } from 'node:fs';
import path from 'node:path';
import { openDatabase, saveState, loadState } from '../src/database.ts';
test('workspace settings and chat round trip', () => {
  const db = openDatabase(':memory:');
  try {
    assert.equal(loadState(db), null);
    saveState(db, { dark:true, recent:['project'], messages:[{role:'user',content:'Hello'}] });
    const state = loadState(db)!;
    assert.equal(state.dark, true);
    assert.equal(state.messages[0].content, 'Hello');
    assert.deepEqual(state.recent, ['project']);
  } finally { db.close(); }
});
test('session tabs, drafts, profiles, split state, and pins survive a database restart', () => {
  const filename = path.join(process.cwd(), '.worktemp', `session-${process.pid}.sqlite`);
  let db = openDatabase(filename);
  try {
    const session = {
      workspaceRoots: ['D:/IDE/work/demo'],
      editorGroups: [['D:/IDE/work/demo/lib/main.dart'], ['D:/IDE/work/demo/test/main_test.dart']],
      activeGroups: ['D:/IDE/work/demo/lib/main.dart', 'D:/IDE/work/demo/test/main_test.dart'],
      focusedGroup: 1,
      splitEditor: true,
      pinned: ['D:/IDE/work/demo/lib/main.dart'],
      drafts: { 'file:///D:/IDE/work/demo/lib/main.dart': 'unsaved edit' },
      profiles: { demo: ['D:/IDE/work/demo'] },
    };
    saveState(db, session);
    db.close();
    db = openDatabase(filename);
    const restored = loadState(db)!;
    assert.deepEqual(restored.workspaceRoots, session.workspaceRoots);
    assert.deepEqual(restored.editorGroups, session.editorGroups);
    assert.deepEqual(restored.activeGroups, session.activeGroups);
    assert.equal(restored.focusedGroup, 1);
    assert.equal(restored.splitEditor, true);
    assert.deepEqual(restored.pinned, session.pinned);
    assert.deepEqual(restored.drafts, session.drafts);
    assert.deepEqual(restored.profiles, session.profiles);
  } finally {
    db.close();
    rmSync(filename, { force: true });
  }
});

