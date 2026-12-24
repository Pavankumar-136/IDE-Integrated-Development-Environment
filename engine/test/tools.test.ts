import test from 'node:test';
import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import { fileURLToPath } from 'node:url';
import readline from 'node:readline';
const hostFile = fileURLToPath(new URL('../src/tools.ts', import.meta.url));
const fixture = fileURLToPath(new URL('./fixtures/adapter.ts', import.meta.url));
for (const kind of ['lsp','dap']) {
  test(kind + ' adapter initialization', {timeout:10000}, async () => {
    const host = spawn(process.execPath, [hostFile], {stdio:['pipe','pipe','pipe']});
    const pending = new Map<number, {resolve:(v:any)=>void; reject:(e:Error)=>void}>();
    let sequence = 0;
    const lines = readline.createInterface({input:host.stdout});
    lines.on('line', line => {
      const m = JSON.parse(line); const p = pending.get(m.id);
      if (!p) return;
      pending.delete(m.id);
      if (m.error) p.reject(new Error(m.error)); else p.resolve(m.result);
    });
    function request(operation:string, args:object = {}) {
      return new Promise<any>((resolve,reject) => {
        const id = ++sequence; pending.set(id,{resolve,reject});
        host.stdin.write(JSON.stringify({id,operation,...args}) + '\n');
      });
    }
    try {
      await request('start',{kind,command:process.execPath,args:[fixture,kind],cwd:process.cwd()});
      const result = await request('call',{method:'initialize',params:{}});
      assert.ok(kind === 'lsp' ? result.capabilities : result.supportsConfigurationDoneRequest);
      await request('stop');
    } finally { host.stdin.end(); host.kill(); lines.close(); }
  });
}

test('LSP workspace/applyEdit reverse requests are forwarded and answered', {timeout:10000}, async () => {
  const host = spawn(process.execPath, [hostFile], {stdio:['pipe','pipe','pipe']});
  const pending = new Map<number, {resolve:(v:any)=>void; reject:(e:Error)=>void}>();
  let sequence = 0;
  let editRequest: any;
  let applied: any;
  const lines = readline.createInterface({input:host.stdout});
  const editSeen = new Promise<any>(resolve => {
    lines.on('line', line => {
      const message = JSON.parse(line);
      if (message.event?.method === 'workspace/applyEdit') {
        editRequest = message.event;
        resolve(message.event);
      }
      if (message.event?.method === 'test/editApplied') applied = message.event.params;
      if (message.id != null && pending.has(message.id)) {
        const request = pending.get(message.id)!; pending.delete(message.id);
        if (message.error) request.reject(new Error(message.error)); else request.resolve(message.result);
      }
    });
  });
  function request(operation:string, args:object = {}) {
    return new Promise<any>((resolve,reject) => {
      const id=++sequence; pending.set(id,{resolve,reject});
      host.stdin.write(JSON.stringify({id,operation,...args})+'\n');
    });
  }
  try {
    await request('start',{kind:'lsp',command:process.execPath,args:[fixture,'lsp-server-request'],cwd:process.cwd()});
    await request('call',{method:'initialize',params:{}});
    const requestMessage = await editSeen;
    assert.equal(requestMessage.serverRequest,true);
    await request('respond',{requestId:requestMessage.id,result:{applied:true}});
    for (let i=0; i<20 && !applied; i++) await new Promise(resolve=>setTimeout(resolve,25));
    assert.deepEqual(applied,{applied:true});
    await request('stop');
  } finally { host.stdin.end(); host.kill(); lines.close(); }
});

