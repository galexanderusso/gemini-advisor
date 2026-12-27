// Starts the connector in a scratch folder under work/ (test mode: made-up home and data folders, the Keychain stood
// in for) and lists its tools as Claude sees them. The manifest's list of tools is written with it.
// Usage: node tools/list-tools.mjs [--connector <folder>] [--manifest]   (--manifest prints the manifest's "tools")
import path from 'node:path';
import fs from 'node:fs';
import { fileURLToPath, pathToFileURL } from 'node:url';

const ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');

export async function listTools(conn = path.join(ROOT, 'connector')) {
  const { Client } = await import(path.join(conn, 'node_modules/@modelcontextprotocol/sdk/dist/esm/client/index.js'));
  const { StdioClientTransport } = await import(path.join(conn, 'node_modules/@modelcontextprotocol/sdk/dist/esm/client/stdio.js'));
  const scratch = path.join(ROOT, 'work', 'self-check-runs', `list-${Date.now()}-${process.pid}`);
  const home = path.join(scratch, 'home'); const data = path.join(scratch, 'data');
  fs.mkdirSync(home, { recursive: true }); fs.mkdirSync(data, { recursive: true });
  const c = new Client({ name: 'list-tools', version: '1' });
  const noSelfExec = pathToFileURL(path.join(ROOT, 'tools', 'no-self-exec.mjs')).href;
  try {
    await c.connect(new StdioClientTransport({ command: process.execPath, args: ['--import', noSelfExec, path.join(conn, 'server/index.js')], env: { ...process.env, HOME: home, ADVISOR_HOME: home, ADVISOR_DATA_DIR: data }, stderr: 'ignore' }));
    const tools = (await c.listTools()).tools;
    const info = c.getInstructions ? c.getInstructions() : '';
    return { tools, instructions: info || '' };
  } finally {
    try { await c.close(); } catch { /* ignore */ }
    fs.rmSync(scratch, { recursive: true, force: true });
  }
}

if (process.argv[1] && path.resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  const i = process.argv.indexOf('--connector');
  const { tools } = await listTools(i > 0 ? path.resolve(process.argv[i + 1]) : undefined);
  if (process.argv.includes('--manifest')) console.log(JSON.stringify(tools.map((t) => ({ name: t.name, description: t.description.split(/(?<=\.)\s/)[0].replace(/\.$/, '') })), null, 2));
  else for (const t of tools) console.log(`${t.name}  ${Object.keys((t.inputSchema && t.inputSchema.properties) || {}).join(', ')}`);
}
