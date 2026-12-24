import test from 'node:test';
import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import { existsSync } from 'node:fs';
import path from 'node:path';

const host = path.resolve('build/windows/x64/runner/Debug/ide_terminal_host.exe');
test('Windows terminal accepts input and exits', {
  skip: process.platform !== 'win32' || !existsSync(host),
  timeout: 15000,
}, async () => {
  const child = spawn(host, ['cmd.exe']);
  let output = '';
  child.stdout.on('data', chunk => { output += chunk.toString(); });
  child.stderr.on('data', chunk => { output += chunk.toString(); });
  function send(type: number, text: string) {
    const data = Buffer.from(text);
    const header = Buffer.alloc(5);
    header[0] = type;
    header.writeUInt32LE(data.length, 1);
    child.stdin.write(Buffer.concat([header, data]));
  }
  send(1, '100;25');
  send(0, 'echo IDE_TERMINAL_OK\r\nexit\r\n');
  const code = await new Promise<number | null>((resolve, reject) => {
    const timer = setTimeout(() => { child.kill(); reject(new Error('Terminal timed out')); }, 10000);
    child.on('error', reject);
    child.on('exit', c => { clearTimeout(timer); resolve(c); });
  });
  assert.equal(code, 0);
  assert.match(output, /\r\nIDE_TERMINAL_OK/);
});

