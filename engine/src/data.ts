import { openDatabase, loadState, saveState } from './database.ts';
let input = '';
for await (const chunk of process.stdin) input += chunk;
try {
  const req = JSON.parse(input);
  const db = openDatabase(req.path);
  try {
    if (req.operation === 'save') { saveState(db, req.state); process.stdout.write('{}'); }
    else if (req.operation === 'load') process.stdout.write(JSON.stringify(loadState(db)));
    else if (req.operation === 'backup') {
      db.prepare('VACUUM INTO ?').run(req.destination);
      process.stdout.write('{}');
    } else throw new Error('Unknown operation');
  } finally { db.close(); }
} catch (e) { process.stderr.write(String(e)); process.exitCode = 1; }

