import test from 'node:test';
import assert from 'node:assert/strict';
import { fileURLToPath } from 'node:url';
import { openDatabase } from '../src/database.ts';
import { indexProject, searchIndex } from '../src/project_index.ts';

test('project index supports text, symbols, full text and nested ignore rules', async () => {
  const root = fileURLToPath(new URL('./fixtures/index_project/', import.meta.url));
  const db = openDatabase(':memory:');
  try {
    await indexProject(db, root);
    assert.equal(searchIndex(db, root, 'apple orchard', 'text')[0]?.line, 2);
    assert.equal(searchIndex(db, root, 'OrchardService', 'symbols')[0]?.line, 1);
    assert.equal(searchIndex(db, root, 'harvest', 'symbols')[0]?.line, 2);
    assert.equal(searchIndex(db, root, 'apple orchard', 'fulltext')[0]?.line, 2);
    assert.equal(searchIndex(db, root, 'hidden needle', 'text').length, 0);
    assert.equal(searchIndex(db, root, 'retained needle', 'text').length, 1);
    const count = await indexProject(db, root);
    assert.ok(count >= 2);
    assert.equal(searchIndex(db, root, 'apple orchard', 'fulltext').length, 1);
  } finally { db.close(); }
});
