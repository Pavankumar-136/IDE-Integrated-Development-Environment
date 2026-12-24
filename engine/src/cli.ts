import path from 'node:path';
import { pathToFileURL } from 'node:url';
import { openDatabase } from './database.ts';
import { indexProject, searchIndex, type SearchMode } from './project_index.ts';
export { parseRules, ignored } from './ignore_rules.ts';

async function main() {
  let input = '';
  for await (const chunk of process.stdin) input += chunk;
  const request = JSON.parse(input) as {
    operation:string; root:string; query:string; database?:string; mode?:SearchMode;
  };
  if (!['search','index'].includes(request.operation)) throw new Error('Unknown operation');
  const db = openDatabase(request.database ?? ':memory:');
  try {
    const count = await indexProject(db,request.root);
    const hits = request.operation === 'search'
      ? searchIndex(db,request.root,request.query,request.mode ?? 'text') : [];
    process.stdout.write(JSON.stringify({hits,count}));
  } finally { db.close(); }
}
if (process.argv[1] && import.meta.url === pathToFileURL(path.resolve(process.argv[1])).href) {
  main().catch(error => { process.stderr.write(String(error)); process.exitCode = 1; });
}
