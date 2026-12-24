import { spawn, type ChildProcessWithoutNullStreams } from 'node:child_process';
import readline from 'node:readline';
import { existsSync } from 'node:fs';
import path from 'node:path';

type Kind = 'lsp' | 'dap';
let child: ChildProcessWithoutNullStreams | undefined;
let kind: Kind = 'lsp';
let sequence = 0;
let buffer = Buffer.alloc(0);
const pending = new Map<number, { resolve: (v: unknown) => void; reject: (e: Error) => void }>();
function emit(value: unknown) { process.stdout.write(JSON.stringify(value) + '\n'); }
function send(value: unknown) {
  if (!child) throw new Error('Adapter is not running');
  const body = Buffer.from(JSON.stringify(value));
  child.stdin.write('Content-Length: ' + body.length + '\r\n\r\n');
  child.stdin.write(body);
}
function receive(message: any) {
  const id = kind === 'lsp' ? message.id : message.request_seq;
  const response = kind === 'lsp' ? ('result' in message || 'error' in message) : message.type === 'response';
  if (response && pending.has(id)) {
    const p = pending.get(id)!; pending.delete(id);
    if (message.error || message.success === false) p.reject(new Error(JSON.stringify(message.error ?? message.message)));
    else p.resolve(kind === 'lsp' ? message.result : message.body);
  } else if (kind === 'lsp' && message.id !== undefined && message.method) {
    // Answer common server requests used by language services.
    if (message.method === 'workspace/configuration') {
      const result = (message.params?.items ?? []).map(() => null);
      send({ jsonrpc: '2.0', id: message.id, result });
    } else if (message.method === 'workspace/applyEdit') {
      emit({ event: { ...message, serverRequest: true } });
    } else {
      send({ jsonrpc: '2.0', id: message.id, result: null });
    }
  } else {
    emit({ event: message });
  }
}
function stop() {
  child?.kill(); child = undefined;
  for (const p of pending.values()) p.reject(new Error('Adapter stopped'));
  pending.clear(); buffer = Buffer.alloc(0);
}
async function handle(req: any) {
  if (req.operation === 'start') {
    stop(); kind = req.kind;
    let executable = req.command;
    if (process.platform === 'win32' && executable === 'dart') {
      for (const dir of (process.env.PATH ?? '').split(path.delimiter)) {
        const candidate = path.join(dir, 'cache', 'dart-sdk', 'bin', 'dart.exe');
        if (existsSync(candidate)) { executable = candidate; break; }
      }
    }
    child = spawn(executable, req.args ?? [], { cwd: req.cwd, stdio: 'pipe' });
    child.stdin.on('error', e => emit({ event: { error: String(e) } }));
    child.stdout.on('data', (chunk: Buffer) => {
      buffer = Buffer.concat([buffer, chunk]);
      while (true) {
        const end = buffer.indexOf('\r\n\r\n');
        if (end < 0) break;
        const header = buffer.subarray(0, end).toString();
        const match = /Content-Length:\s*(\d+)/i.exec(header);
        if (!match) { emit({ event: { error: 'Invalid adapter frame' } }); buffer = Buffer.alloc(0); break; }
        const length = Number(match[1]);
        if (buffer.length < end + 4 + length) break;
        const body = buffer.subarray(end + 4, end + 4 + length);
        buffer = buffer.subarray(end + 4 + length);
        try { receive(JSON.parse(body.toString())); } catch (e) { emit({ event: { error: String(e) } }); }
      }
    });
    child.stderr.on('data', data => emit({ event: { stderr: data.toString() } }));
    child.on('error', e => emit({ event: { error: String(e) } }));
    child.on('exit', code => {
      for (const p of pending.values()) p.reject(new Error('Adapter exited: ' + code));
      pending.clear(); emit({ event: { exited: code } });
    });
    return null;
  }
  if (req.operation === 'stop') { stop(); return null; }
  if (req.operation === 'respond') {
    send({ jsonrpc: '2.0', id: req.requestId, result: req.result });
    return null;
  }
  if (req.operation === 'notify') {
    send({ jsonrpc: '2.0', method: req.method, params: req.params }); return null;
  }
  if (req.operation === 'call') {
    const id = ++sequence;
    const promise = new Promise((resolve, reject) => pending.set(id, { resolve, reject }));
    send(kind === 'lsp' ? { jsonrpc: '2.0', id, method: req.method, params: req.params }
      : { seq: id, type: 'request', command: req.method, arguments: req.params ?? {} });
    return await promise;
  }
  throw new Error('Unknown operation');
}
const lines = readline.createInterface({ input: process.stdin });
lines.on('line', line => {
  let req: any;
  try { req = JSON.parse(line); } catch { return; }
  handle(req).then(result => emit({ id: req.id, result })).catch(error => emit({ id: req.id, error: String(error) }));
});
lines.on('close', stop);

