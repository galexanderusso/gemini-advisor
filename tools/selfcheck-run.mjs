// Runs the connector's self-check from a scratch folder under work/, never on the real data folder, the real home
// folder or the real Keychain: the copy started here runs on work/self-check-runs/<run>/home and /data, which puts it
// in test mode (lib/config.js), so its Keychain is a stand-in file too. That copy refuses to start Node again, as the
// Claude app's built-in Node does (tools/no-self-exec.mjs).
// Usage: node tools/selfcheck-run.mjs [--connector <folder>] [--keep]
import path from 'node:path';
import fs from 'node:fs';
import { fileURLToPath, pathToFileURL } from 'node:url';
const ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const i = process.argv.indexOf('--connector');
const CONN = i > 0 ? path.resolve(process.argv[i + 1]) : path.join(ROOT, 'connector');
const { Client } = await import(path.join(CONN, 'node_modules/@modelcontextprotocol/sdk/dist/esm/client/index.js'));
const { StdioClientTransport } = await import(path.join(CONN, 'node_modules/@modelcontextprotocol/sdk/dist/esm/client/stdio.js'));
const scratch = path.join(ROOT, 'work', 'self-check-runs', `run-${Date.now()}`);
const home = path.join(scratch, 'home'); const data = path.join(scratch, 'data');
fs.mkdirSync(home, { recursive: true }); fs.mkdirSync(data, { recursive: true });
const c = new Client({ name: 'selfcheck-run', version: '1' });
const noSelfExec = pathToFileURL(path.join(ROOT, 'tools', 'no-self-exec.mjs')).href;
await c.connect(new StdioClientTransport({ command: process.execPath, args: ['--import', noSelfExec, path.join(CONN, 'server/index.js')], env: { ...process.env, HOME: home, ADVISOR_HOME: home, ADVISOR_DATA_DIR: data, ADVISOR_SELFCHECK_KEEP: process.argv.includes('--keep') ? 'yes' : '' }, stderr: 'inherit' }));
// The self-check takes longer than a tool may answer in: it goes on in the background, and the status gives its report.
let text = (await c.callTool({ name: 'advisor_status', arguments: { self_check: true } }, undefined, { timeout: 900_000 })).content.map((x) => x.text).join('\n');
const reportFile = path.join(data, 'self-check-report.txt');
for (let i = 0; i < 900 && !/^Self-check of /.test(text); i++) {
  await new Promise((r) => setTimeout(r, 1000));
  const st = (await c.callTool({ name: 'advisor_status', arguments: {} })).content.map((x) => x.text).join('\n');
  if (!/A self-check is running now/.test(st) && fs.existsSync(reportFile)) text = fs.readFileSync(reportFile, 'utf8');
}
console.log(text);
await c.close();
const ok = /: PASSED,/.test(text);
if (ok && !process.argv.includes('--keep')) fs.rmSync(scratch, { recursive: true, force: true });
process.exit(ok ? 0 : 1);
