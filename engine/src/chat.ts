import readline from 'node:readline';
import { Readable } from 'node:stream';

type Message = { role: string; content: string };
type Request = { provider: string; model: string; messages: Message[]; temperature?: number };
function emit(value: unknown) { process.stdout.write(JSON.stringify(value) + '\n'); }
function key(name: string): string {
  const value = process.env[name];
  if (!value) throw new Error(name + ' is not set for the desktop application process');
  return value;
}
async function chat(req: Request) {
  let url: string, headers: Record<string,string>, body: unknown;
  const messages = req.messages.filter(m => m.role === 'user' || m.role === 'assistant');
  if (req.provider === 'openai') {
    url = 'https://api.openai.com/v1/chat/completions';
    headers = { 'Content-Type':'application/json', Authorization:'Bearer ' + key('OPENAI_API_KEY') };
    body = { model:req.model, messages, stream:true, ...(req.temperature == null ? {} : {temperature:req.temperature}) };
  } else if (req.provider === 'gemini') {
    url = 'https://generativelanguage.googleapis.com/v1beta/models/' + encodeURIComponent(req.model) + ':streamGenerateContent?alt=sse';
    headers = { 'Content-Type':'application/json', 'x-goog-api-key':key('GEMINI_API_KEY') };
    body = { contents:messages.map(m => ({role:m.role === 'assistant' ? 'model' : 'user', parts:[{text:m.content}]})),
      ...(req.temperature == null ? {} : {generationConfig:{temperature:req.temperature}}) };
  } else if (req.provider === 'claude') {
    url = 'https://api.anthropic.com/v1/messages';
    headers = { 'Content-Type':'application/json', 'x-api-key':key('ANTHROPIC_API_KEY'), 'anthropic-version':'2023-06-01' };
    body = { model:req.model, messages, stream:true, max_tokens:4096,
      ...(req.temperature == null ? {} : {temperature:req.temperature}) };
  } else { throw new Error('Unknown provider'); }
  const response = await fetch(url, { method:'POST', headers, body:JSON.stringify(body) });
  if (!response.ok) throw new Error('Provider returned HTTP ' + response.status + ': ' + (await response.text()).slice(0, 1000));
  if (!response.body) throw new Error('Empty provider response');
  const lines = readline.createInterface({ input:Readable.fromWeb(response.body as any), crlfDelay:Infinity });
  for await (const line of lines) {
    if (!line.startsWith('data:')) continue;
    const payload = line.slice(5).trim();
    if (!payload || payload === '[DONE]') continue;
    let data: any;
    try { data = JSON.parse(payload); } catch { continue; }
    if (data.error || data.type === 'error') throw new Error(JSON.stringify(data.error ?? data));
    const text = req.provider === 'openai' ? data.choices?.[0]?.delta?.content
      : req.provider === 'gemini' ? data.candidates?.[0]?.content?.parts?.map((p: any) => p.text ?? '').join('')
      : data.type === 'content_block_delta' ? data.delta?.text : '';
    if (text) emit({ text });
  }
}
let input = '';
for await (const chunk of process.stdin) input += chunk;
try { await chat(JSON.parse(input)); }
catch (e) { emit({ error:String(e) }); process.exitCode = 1; }

