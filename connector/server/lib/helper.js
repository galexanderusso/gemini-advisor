// The way to the connector's signed helper (AdvisorHelper.app, beside the server folder). The helper holds the key to
// Google and is the one door to the network: this program never sees the key and has no way to Google of its own. It
// asks in lines of JSON over the helper's pipes; the helper decides what is allowed (the mode, the key, the monthly cap,
// the self-check) and keeps the settings, their fingerprint and the spend count.
// In a self-check or test run the helper is started in its self-test mode: it then works for the stand-in of Google on
// this Mac only, with a made-up key in the run folder, and has no way to the real one.
import path from 'node:path';
import readline from 'node:readline';
import { fileURLToPath } from 'node:url';
import { spawn } from 'node:child_process';
import { TEST_RUN, testSetting } from './config.js';
import { UserError } from './text.js';

export const HELPER = path.join(path.dirname(fileURLToPath(import.meta.url)), '..', '..', 'AdvisorHelper.app', 'Contents', 'MacOS', 'AdvisorHelper');
// The request may or may not have reached Google. Nothing is sent again.
export class NoAnswer extends UserError {}
// Google answered with a refusal or an error: status is the HTTP status, code Google's own code.
export class GoogleError extends UserError { constructor(m, status, code) { super(m); this.status = status; this.code = code; } }
// Refused by the helper before anything was sent: switched off, no key, cap reached, self-check, settings.
export class Refused extends UserError { constructor(m, kind) { super(m); this.kind = kind; } }

// One running helper. `run` and `port`: its self-test mode, for the stand-in of Google of one self-check or test run.
export function openHelper({ run = '', port = '', settings = {}, onEnd = () => {}, helloMs = 30_000 } = {}) {
  const waiting = new Map(); let next = 1; let over = '';
  const p = spawn(HELPER, run ? ['--self-test', run, String(port)] : ['--serve'], { stdio: ['pipe', 'pipe', 'ignore'], env: run ? settings : {} });
  let hello = null;
  const end = (why) => {
    if (over) return;
    over = why; clearTimeout(hello); onEnd();
    for (const w of waiting.values()) w.reject(w.send ? new NoAnswer(`The connector's helper stopped in the middle (${why}); it is not known whether Google received the request. It is not sent again.`) : new UserError(`The connector's helper stopped (${why}). Try again.`));
    waiting.clear();
  };
  p.on('error', (e) => end(`it could not be started: ${e.code || e.message}`));
  p.on('close', (code, signal) => end(signal || (code === 3 ? 'this copy is a test build: its helper is not signed and works only inside a self-check' : `code ${code}`)));
  p.stdin.on('error', () => {});
  readline.createInterface({ input: p.stdout, crlfDelay: Infinity }).on('line', (l) => {
    let o; try { o = JSON.parse(l); } catch { return; }
    clearTimeout(hello);
    const w = waiting.get(o.id); if (!w) return;
    waiting.delete(o.id);
    if (o.ok) w.resolve(o); else w.reject(refusal(o));
  });
  // Asks one thing and gives the answer. No time limit here: the helper has its own for every step.
  const ask = (what, request = {}, { send = false } = {}) => new Promise((resolve, reject) => {
    if (over) { reject(new UserError(`The connector's helper stopped (${over}). Try again; if it stays so, install the connector again.`)); return; }
    const id = next++;
    waiting.set(id, { resolve, reject, send });
    p.stdin.write(`${JSON.stringify({ ...request, id, do: what })}\n`);
  });
  hello = setTimeout(() => { end('it did not answer'); p.kill(); }, helloMs);
  ask('about').catch(() => {});
  return { ask, close: () => p.stdin.end() };
}
function refusal(o) {
  if (o.kind === 'doubt') return new NoAnswer(o.text);
  if (o.kind === 'google') return new GoogleError(o.text, Number(o.status) || 0, o.detail || '');
  if (['off', 'nokey', 'cap', 'selfcheck', 'settings', 'wait', 'unreached', 'parent', 'keychain', 'locked', 'size'].includes(o.kind)) { const e = new Refused(o.text, o.kind); e.status = Number(o.status) || 0; e.local = o.detail === 'local'; return e; }
  return new UserError(o.text || 'The connector\'s helper refused.');
}
// The helper of this copy of the connector, started when it is first needed and again if it has stopped. In a self-check
// or test run it gets the run's folder, the stand-in's port and the settings of the test, and nothing else.
let helper = null;
const TEST_NAMES = ['ADVISOR_GATE', 'ADVISOR_CLIENT', 'ADVISOR_MONTH', 'ADVISOR_RESEND_MS', 'ADVISOR_OTHERS_MS', 'ADVISOR_TOUCH_MS', 'ADVISOR_END_MS'];
export function ask(what, request, opts) {
  // A test run without a stand-in of Google (the copy that only starts the self-check) starts no helper at all.
  if (TEST_RUN && !testSetting('ADVISOR_TEST_GOOGLE_PORT')) return Promise.reject(new UserError('In this test run there is no stand-in of Google, so no helper is started.'));
  if (!helper) {
    const mine = openHelper({ ...(TEST_RUN ? { run: TEST_RUN, port: testSetting('ADVISOR_TEST_GOOGLE_PORT'), settings: Object.fromEntries(TEST_NAMES.map((n) => [n, testSetting(n)]).filter(([, v]) => v)) } : {}), onEnd: () => { if (helper === mine) helper = null; } });
    helper = mine;
  }
  return helper.ask(what, request, opts);
}
export function closeHelper() { if (helper) { helper.close(); helper = null; } }

// For the self-check only: the helper once, in its self-test mode for one run, for what has no tool (the menu bar's
// switch, its lines and its pictures). The helper takes these only in its self-test mode, on a folder of a self-check run.
export function helperOnce(run, port, what, settings = {}) {
  return new Promise((resolve) => {
    const p = spawn(HELPER, ['--self-test', run, String(port), what], { stdio: ['ignore', 'ignore', 'ignore'], env: settings });
    const t = setTimeout(() => p.kill(), 30_000);
    p.on('close', (code) => { clearTimeout(t); resolve(code); });
    p.on('error', () => { clearTimeout(t); resolve(-1); });
  });
}
