// The case archive (brief, section 9): for every case and round, the full text of what was sent and Gemini's raw reply,
// one folder per case, in the folder named in the settings, for the user to audit what Claude reported. When that folder
// is missing, the archive goes to the connector's own data folder and the status says so. Nothing in the archive is ever
// deleted or replaced by the program: every file is written new ("wx"), a name already taken gets a number. The one file
// there that is written again is this Mac's total of the month, which the helper keeps (helper/Others.swift).
import fs from 'node:fs';
import fsp from 'node:fs/promises';
import path from 'node:path';
import { resolvePlace } from './guard.js';
import { STANDING, howSent } from './request.js';

// Where the archive goes now: { dir, fallback, why }.
export function archiveRoot(settings, home, data) {
  const own = path.join(data, 'archive');
  const named = settings && settings.archive_folder;
  if (!named) return { dir: own, fallback: true, why: 'no archive folder is set in the settings' };
  let abs = '';
  try { abs = resolvePlace(named, home).abs; } catch (e) { return { dir: own, fallback: true, why: `the archive folder of the settings is not understood (${e.message})` }; }
  try { if (fs.statSync(abs).isDirectory()) return { dir: abs, fallback: false, why: '' }; } catch { /* missing */ }
  return { dir: own, fallback: true, why: `the archive folder of the settings (${named}) is not on this Mac` };
}

const safe = (s) => String(s || '').replace(/[/\\:\u0000-\u001f]/g, '-').replace(/^\.+/, '').trim().slice(0, 60) || 'case';

async function writeNew(dir, name, data) {
  const ext = path.extname(name); const base = name.slice(0, name.length - ext.length);
  for (let n = 1; n < 500; n++) {
    const f = path.join(dir, n === 1 ? name : `${base} (${n})${ext}`);
    try { await fsp.writeFile(f, data, { flag: 'wx', mode: 0o600 }); return f; } catch (e) { if (e.code !== 'EEXIST') throw e; }
  }
  throw new Error('too many files of that name');
}

// The folder of one case, made when its first round is sent. Its place is kept in the case record, so that every round
// of a case goes into the same folder even if the settings change meanwhile.
export async function caseFolder(c, settings, home, data) {
  if (c.archive && fs.existsSync(c.archive)) return c.archive;
  const root = archiveRoot(settings, home, data);
  await fsp.mkdir(root.dir, { recursive: true, mode: 0o700 });
  const dir = path.join(root.dir, `${c.created.slice(0, 10)} ${c.created.slice(11, 16).replace(':', '')} ${safe(c.label)} ${c.id}`);
  await fsp.mkdir(dir, { recursive: true, mode: 0o700 });
  return dir;
}

// What was sent in one round: the body exactly as the helper sent it, with each file's data replaced by its name and
// SHA-256 (the file itself is copied beside it), and the same in words.
export async function archiveSent(dir, c, round, sent, docs) {
  const n = round.n;
  if (n === 1) {
    const dd = path.join(dir, 'documents'); await fsp.mkdir(dd, { recursive: true, mode: 0o700 });
    for (const d of docs) {
      const nm = `${d.n} ${safe(d.name)}`;
      if (d.data) await writeNew(dd, nm, Buffer.from(d.data, 'base64'));
      else await writeNew(dd, `${nm}.txt`, d.text);
    }
  }
  await writeNew(dir, `round-${n}-sent.json`, `${JSON.stringify(sent, null, 2)}\n`);
  const words = [`# Round ${n} of case ${c.id}: what was sent`, '', `Label: ${c.label}`, `Kind: ${round.type}`, `Model: ${round.model}, thinking level ${round.level} (switch: ${round.mode === 'power' ? 'Power' : round.mode === 'on' ? 'On' : round.mode || '?'})`, `Sent: ${round.sent_at || '?'}`, '',
    '## Standing instruction (system instruction)', '', STANDING, ''];
  if (n === 1) {
    words.push('## Documents', '');
    for (const d of docs) words.push(`${d.n}. ${d.name} (${d.source}; sent ${howSent(d)}; ${d.bytes} bytes; SHA-256 ${d.sha256})${d.kind === 'text' ? '\n\n```\n' + d.text + '\n```' : ': the file itself is copied in documents/'}${d.part ? '\n\nSent directly after the file, as text (read from the same file by the connector):\n\n```\n' + d.part + '\n```' : ''}`, '');
    if (!docs.length) words.push('None.', '');
    words.push('## Case file', '', c.case_file || '(none)', '', '## Question', '', c.question, '');
  } else {
    words.push(`## Challenge (round ${n})`, '', round.challenge, '', 'The documents, case file, question and every earlier reply of this case were sent again with it, unchanged (see round-1-sent.md and the earlier replies).', '');
  }
  await writeNew(dir, `round-${n}-sent.md`, words.join('\n'));
}
export async function archiveReply(dir, round, raw, text) {
  await writeNew(dir, `round-${round.n}-reply.json`, `${JSON.stringify(raw, null, 2)}\n`);
  await writeNew(dir, `round-${round.n}-reply.md`, `# Round ${round.n}: Gemini's reply as it came\n\nState: ${round.state}${round.finish ? ` (${round.finish})` : ''}${round.no_answer && round.error ? `: ${round.error}` : ''}\n\n${text || '(no text)'}\n`);
}
export async function archiveNote(dir, name, text) { try { await writeNew(dir, name, text); } catch { /* the log has it too */ } }
