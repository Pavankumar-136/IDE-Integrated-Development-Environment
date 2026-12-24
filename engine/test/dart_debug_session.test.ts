import test from 'node:test';
import assert from 'node:assert/strict';
import { existsSync, mkdirSync } from 'node:fs';
import { spawn } from 'node:child_process';
import { fileURLToPath } from 'node:url';
import readline from 'node:readline';

const root = fileURLToPath(new URL('../../', import.meta.url));
const hostFile = fileURLToPath(new URL('../src/tools.ts', import.meta.url));
const program = fileURLToPath(new URL('./fixtures/debug_smoke.dart', import.meta.url));
const dart = process.env.DART_EXECUTABLE ?? 'C:/Users/HP/flutter/bin/cache/dart-sdk/bin/dart.exe';

test('Dart adapter launches a real program and inspects a breakpoint', {
  timeout: 60000,
  skip: !existsSync(dart),
}, async () => {
  const dartAppData = fileURLToPath(new URL('../../.worktemp/dart-appdata/', import.meta.url));
  mkdirSync(dartAppData, { recursive: true });
  const host = spawn(process.execPath, [hostFile], {
    cwd: root,
    stdio: ['pipe', 'pipe', 'pipe'],
    env: {
      ...process.env,
      APPDATA: dartAppData,
      LOCALAPPDATA: dartAppData,
      DART_SUPPRESS_ANALYTICS: '1',
      FLUTTER_SUPPRESS_ANALYTICS: '1',
    },
  });
  const pending = new Map<number, { resolve: (v: any) => void; reject: (e: Error) => void }>();
  const events: any[] = [];
  let sequence = 0;
  const lines = readline.createInterface({ input: host.stdout });
  lines.on('line', line => {
    const message = JSON.parse(line);
    if (message.event) {
      events.push(message.event);
      return;
    }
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
  async function waitEvent(name: string, matches: (event: any) => boolean = () => true) {
    for (let attempt = 0; attempt < 80; attempt++) {
      const event = events.find(value => value.event === name && matches(value));
      if (event) return event;
      await new Promise(resolve => setTimeout(resolve, 100));
    }
    throw new Error(`Timed out waiting for DAP ${name}: ${JSON.stringify(events)}`);
  }
  try {
    await request('start', { kind: 'dap', command: dart, args: ['debug_adapter'], cwd: root });
    const capabilities = await request('call', {
      method: 'initialize',
      params: { adapterID: 'dart', linesStartAt1: true, columnsStartAt1: true, pathFormat: 'path' },
    });
    assert.ok(capabilities);
    await waitEvent('initialized');
    const launch = request('call', {
      method: 'launch',
      params: { program, cwd: root, args: [], console: 'terminal', stopOnEntry: true },
    });
    launch.catch(() => {});
    const breakpoints = await request('call', {
      method: 'setBreakpoints',
      params: { source: { path: program }, breakpoints: [{ line: 6 }] },
    });
    assert.ok(breakpoints.breakpoints.length > 0);
    await request('call', { method: 'configurationDone', params: {} });
    const entryStopped = await waitEvent('stopped');
    const threads = await request('call', { method: 'threads', params: {} });
    const entryStack = await request('call', {
      method: 'stackTrace',
      params: { threadId: threads.threads[0]?.id ?? entryStopped.body.threadId },
    });
    assert.ok(entryStack?.stackFrames?.length > 0, JSON.stringify({ entryStopped, threads, entryStack, events }));
    await request('call', { method: 'next', params: { threadId: entryStopped.body.threadId } });
    const stepped = await waitEvent('stopped', event => event.body.reason === 'step');
    const steppedStack = await request('call', {
      method: 'stackTrace',
      params: { threadId: stepped.body.threadId },
    });
    assert.ok(steppedStack?.stackFrames?.length > 0, JSON.stringify({ stepped, steppedStack, events }));
    const scopes = await request('call', {
      method: 'scopes',
      params: { frameId: steppedStack.stackFrames[0].id },
    });
    assert.ok(scopes.scopes.length > 0);
    const variables = await request('call', {
      method: 'variables',
      params: { variablesReference: scopes.scopes[0].variablesReference },
    });
    assert.ok(variables.variables.some((value: any) => value.name === 'answer'));
    await request('call', { method: 'continue', params: { threadId: stepped.body.threadId } });
    const breakpoint = await waitEvent('stopped', event => event.body.reason === 'breakpoint');
    assert.equal(breakpoint.body.reason, 'breakpoint');
    await request('call', { method: 'disconnect', params: { terminateDebuggee: true } });
  } finally {
    host.stdin.end();
    host.kill();
    lines.close();
  }
});
