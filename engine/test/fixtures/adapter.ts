import readline from 'node:readline';
const kind = process.argv[2];
let buffer = Buffer.alloc(0);
process.stdin.on('data', chunk => {
  buffer = Buffer.concat([buffer, chunk]);
  while (true) {
    const end = buffer.indexOf('\r\n\r\n');
    if (end < 0) return;
    const length = Number(/Content-Length:\s*(\d+)/i.exec(buffer.subarray(0,end).toString())?.[1]);
    if (buffer.length < end + 4 + length) return;
    const message = JSON.parse(buffer.subarray(end+4,end+4+length).toString());
    buffer = buffer.subarray(end+4+length);
    if (kind === 'lsp-server-request' && message.id === 900) {
      const body = Buffer.from(JSON.stringify({jsonrpc:'2.0',method:'test/editApplied',params:message.result}));
      process.stdout.write('Content-Length: ' + body.length + '\r\n\r\n');
      process.stdout.write(body);
      continue;
    }
    if (message.id == null && message.seq == null) continue;
    if (kind === 'lsp-server-request' && message.method === 'initialize') {
      for (const reply of [
        {jsonrpc:'2.0',id:message.id,result:{capabilities:{}}},
        {jsonrpc:'2.0',id:900,method:'workspace/applyEdit',params:{edit:{changes:{}}}},
      ]) {
        const body = Buffer.from(JSON.stringify(reply));
        process.stdout.write('Content-Length: ' + body.length + '\r\n\r\n');
        process.stdout.write(body);
      }
      continue;
    }
    const reply = kind === 'lsp' ? {jsonrpc:'2.0',id:message.id,result:{capabilities:{}}}
      : {seq:1,type:'response',request_seq:message.seq,success:true,command:message.command,body:{supportsConfigurationDoneRequest:true}};
    const body = Buffer.from(JSON.stringify(reply));
    process.stdout.write('Content-Length: ' + body.length + '\r\n\r\n');
    process.stdout.write(body);
  }
});

