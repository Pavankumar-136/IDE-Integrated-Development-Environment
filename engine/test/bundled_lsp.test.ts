import test from 'node:test';
import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import { mkdirSync, writeFileSync } from 'node:fs';
import { fileURLToPath, pathToFileURL } from 'node:url';
import path from 'node:path';
import readline from 'node:readline';

const root = fileURLToPath(new URL('../../', import.meta.url));
const hostFile = fileURLToPath(new URL('../src/tools.ts', import.meta.url));
const servers = [
  ['TypeScript', 'typescript-language-server/lib/cli.mjs'],
  ['JSON', 'vscode-langservers-extracted/bin/vscode-json-language-server'],
  ['YAML', 'yaml-language-server/bin/yaml-language-server'],
  ['Python', 'pyright/langserver.index.js'],
] as const;

for (const [name, entry] of servers) {
  test(`bundled ${name} language server initializes`, { timeout: 60000 }, async () => {
    const host = spawn(process.execPath, [hostFile], { cwd: root, stdio: ['pipe', 'pipe', 'pipe'] });
    const pending = new Map<number, { resolve: (v: any) => void; reject: (e: Error) => void }>();
    let sequence = 0;
    const lines = readline.createInterface({ input: host.stdout });
    lines.on('line', line => {
      const message = JSON.parse(line);
      const request = pending.get(message.id);
      if (!request) return;
      pending.delete(message.id);
      if (message.error) request.reject(new Error(message.error));
      else request.resolve(message.result);
    });
    function request(operation: string, args: object = {}) {
      return new Promise<any>((resolve, reject) => {
        const id = ++sequence;
        pending.set(id, { resolve, reject });
        host.stdin.write(JSON.stringify({ id, operation, ...args }) + '\n');
      });
    }
    try {
      await request('start', {
        kind: 'lsp',
        command: process.execPath,
        args: [fileURLToPath(new URL(`../../tools/language-servers/node_modules/${entry}`, import.meta.url)), '--stdio'],
        cwd: root,
      });
      const result = await request('call', {
        method: 'initialize',
        params: {
          processId: null,
          rootUri: new URL('../../', import.meta.url).href,
          capabilities: { workspace: { configuration: true, workspaceFolders: true } },
        },
      });
      assert.ok(result?.capabilities, `${name} did not return LSP capabilities`);
      await request('notify', { method: 'initialized', params: {} });
      if (name === 'TypeScript') {
        const folder = path.join(root, '.worktemp', 'lsp-smoke');
        mkdirSync(folder, { recursive: true });
        const source = path.join(folder, 'fruit.ts');
        const text = 'export function fruitCount() { return 42; }\nfruitCount();\n';
        writeFileSync(source, text);
        const uri = pathToFileURL(source).href;
        await request('notify', {
          method: 'textDocument/didOpen',
          params: { textDocument: { uri, languageId: 'typescript', version: 1, text } },
        });
        const hover = await request('call', {
          method: 'textDocument/hover',
          params: { textDocument: { uri }, position: { line: 1, character: 3 } },
        });
        assert.ok(hover?.contents, 'TypeScript hover returned no symbol details');
        const references = await request('call', {
          method: 'textDocument/references',
          params: {
            textDocument: { uri },
            position: { line: 1, character: 3 },
            context: { includeDeclaration: true },
          },
        });
        assert.ok(Array.isArray(references) && references.length >= 2);
        const renamed = await request('call', {
          method: 'textDocument/rename',
          params: { textDocument: { uri }, position: { line: 1, character: 3 }, newName: 'fruitTotal' },
        });
        assert.ok(renamed?.changes || renamed?.documentChanges, 'TypeScript rename returned no workspace edit');
      }
      await request('stop');
    } finally {
      host.stdin.end();
      host.kill();
      lines.close();
    }
  });
}
