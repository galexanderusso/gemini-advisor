// The tools of a case: open one (advisor_start_case, advisor_ask_direct), collect it, challenge it, cancel it, list them.
import { z } from 'zod';
import { tool } from '../core/server.js';
import { HOME, DATA, log, ask, admit, client, current, UserError } from '../core/setup.js';
import { makeCases } from '../lib/cases.js';
import { readDocument } from '../lib/request.js';
import { closedPaths, resolvePlace } from '../lib/guard.js';
import { fileURLToPath } from 'node:url';
import path from 'node:path';

let last = null; let known = null;
export const settingsNow = () => last;
// The settings last read, also when the helper cannot read them just now (a closed Keychain): where a round already sent
// is archived and how long it may run are never taken from the defaults because of that.
const settingsKnown = () => { if (last && last.settings) known = last.settings; return known; };
export async function fresh(offer = false) { last = await current(offer); settingsKnown(); return last; }
const cases = makeCases({ DATA, HOME, ask, log, client, settingsNow, settingsKnown, refresh: () => fresh() });
export { cases };

const PROGRAM = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..', '..');
const MAX_DOCS = 50;
const doc = z.object({
  path: z.string().optional().describe('A file as Mac Files, Tresorit Files or Box Drive show it: "~/Documents/...", "iCloud Drive/...", "Tresorit/<tresor>/...", "Box Drive/...".'),
  name: z.string().optional().describe('With text: a short name for the document.'),
  text: z.string().optional().describe('The document given as text, instead of a path.'),
}).describe('One document, sent whole: a path, or a name and text.');

// The documents are read in the background of the call, within its time; the case then continues by itself.
async function opening({ kind, question, case_file: caseFile = '', documents = [], role, label }) {
  if (!question || !String(question).trim()) throw new UserError('The question is empty. Nothing was sent.');
  if (documents.length > MAX_DOCS) throw new UserError(`At most ${MAX_DOCS} documents go with one case. Nothing was sent.`);
  for (const [i, d] of documents.entries()) {
    const hasPath = d.path != null && String(d.path).trim() !== ''; const hasText = d.text != null;
    if (hasPath === hasText) throw new UserError(`Document ${i + 1}: give either a path or a text, not ${hasPath ? 'both' : 'neither'}. Nothing was sent.`);
  }
  const st = await admit(); last = st;
  const s = st.settings;
  const ctx = { home: HOME, data: DATA, closed: closedPaths(s.closed_folders, HOME), own: [PROGRAM, archivePlace(s)].filter(Boolean) };
  const readDocs = async () => {
    const out = [];
    for (const [i, d] of documents.entries()) out.push(await readDocument(d, i + 1, ctx));
    return out;
  };
  return cases.open({ kind, question: String(question), caseFile: String(caseFile || ''), docs: documents, role, label: label || String(question).slice(0, 60), readDocs, st });
}
function archivePlace(s) { try { return s.archive_folder ? resolvePlace(s.archive_folder, HOME).abs : path.join(DATA, 'archive'); } catch { return ''; } }

tool('advisor_start_case',
  'Consult Gemini on a case: opens it and returns at once with a case ID, its size and estimated cost; Google works on it in the background. Collect the reply with advisor_collect. The first round is blind: write your own answer first, and never put it or your view into the question or the case file. Documents are sent whole: PDF, pictures, Word, Excel, PowerPoint and OpenDocument as files, other kinds as their text. A file goes to Google whole, but Gemini is shown what Google makes of it: a Word or PowerPoint file as pictures of its pages, a PDF as pictures and text, an Excel file as text. The connector adds as text, after the file, what a picture does not show: for Word the whole text with tracked changes, comments, hidden text and the file\'s properties; for PowerPoint the slides\' text, speaker notes and comments; for a PDF the notes on its pages and its form fields; for Excel hidden rows and columns and threaded comments. The result says for each document what was added, in counts; where it says that something could not be read, or is not read for that kind of file, Gemini did not see it: tell the user. role "advisor" (default) or "code". The depth is set by the switch alone (On: standard, Power: full); there is no depth input, and nothing in a chat or a skill chooses another. The reply names the state and level used (for example "On, medium") for your footer, and how long such a round usually takes. Refused while the connector is switched off.',
  {
    question: z.string().describe('The question, as Gemini should answer it. Never your own answer.'),
    case_file: z.string().optional().describe('The facts and context of the case, as text. Never your own answer or view.'),
    documents: z.array(doc).optional().describe('Documents sent whole with the case, at most 50.'),
    role: z.enum(['advisor', 'code']).optional().describe('advisor (default) or code.'),
    label: z.string().optional().describe('A short label for the log, the list of cases and the menu bar.'),
  },
  { sends: true, late: 'The case may still have been opened: call advisor_list_cases in a moment.' },
  (a) => opening({ ...a, kind: 'case', role: a.role || 'advisor' }));

tool('advisor_ask_direct',
  'For "let me hear Gemini": passes the user\'s own question to Gemini word for word, with any documents the user named (sent as in advisor_start_case: a file whole, and after it as text what a picture of its pages does not show; the result says for each document what was added). Returns at once with a case ID; collect the reply with advisor_collect and show it to the user in full and unedited. The depth is the switch\'s (On: standard, Power: full), as in advisor_start_case; the reply names the state and level used. Refused while the connector is switched off.',
  {
    question: z.string().describe('The user\'s question, word for word.'),
    documents: z.array(doc).optional().describe('Documents the user named, sent whole.'),
    label: z.string().optional().describe('A short label for the log and the list of cases.'),
  },
  { sends: true, late: 'The question may still have been opened as a case: call advisor_list_cases in a moment.' },
  (a) => opening({ ...a, kind: 'direct', role: 'advisor' }));

tool('advisor_collect',
  'The state of a case (preparing, queued, running, done, failed, cancelled) and, when done, Gemini\'s reply with its token counts, cost, time taken and finish reason; each round names the state and level it went with (for example "Power, high"), and a running round the time so far. Waits up to 45 seconds for a running case (wait_seconds, default 40); call it again until the case is done. A finished result stays available. A round that Google completed with a reply that holds no answer is reported as failed ("no answer"), with what came shown as it came: it was charged, and a new case is the way to ask again, never a challenge round. Works also while the connector is switched off.',
  { case_id: z.string().describe('The case ID from advisor_start_case, advisor_ask_direct or advisor_list_cases.'), wait_seconds: z.number().min(0).max(42).optional().describe('How long to wait for a running case, 0 to 42 seconds (default 40).') },
  { seconds: 45, late: 'Call advisor_collect again.' },
  async ({ case_id: id, wait_seconds: w }) => { await fresh().catch(() => {}); return cases.collect(String(id).trim(), w ?? 40); });

tool('advisor_continue_case',
  'Adds one challenge round to a case that is done: your position and reasons go in, and Gemini must take each point and maintain or concede it, with reasons. No documents and no paths: the case is sent again exactly as it was, with every earlier reply. The number of rounds per case is limited by a setting (default 2). Returns at once with the round\'s own estimated cost and how long such a round usually takes; collect the reply with advisor_collect. Refused while switched off or at the monthly cap, and after a round that failed or held no answer: a challenge round is never the way to get a first answer, because it shows Gemini your position.',
  { case_id: z.string().describe('The case ID.'), position: z.string().describe('Your position and its reasons, point by point.'), documents: z.any().optional().describe('Not taken: a challenge round carries no new documents. Given, the round is refused.') },
  { sends: true, late: 'The round may still have been added: call advisor_collect in a moment.' },
  async ({ case_id: id, position, documents }) => {
    if (documents !== undefined) throw new UserError('A challenge round takes no documents and no paths: it reuses the case exactly as it was sent. Nothing was sent. To add a document, open a new case.');
    if (!position || !String(position).trim()) throw new UserError('The position is empty. Nothing was sent.');
    const st = await admit(); last = st;
    return cases.challenge(String(id).trim(), String(position), st);
  });

tool('advisor_cancel_case',
  'Stops a case: one still waiting is not sent at all; one running at Google is told to stop (what Google did until then may be charged).',
  { case_id: z.string().describe('The case ID.') },
  { change: true },
  async ({ case_id: id }) => { const r = await cases.cancel(String(id).trim()); return r; });

tool('advisor_list_cases',
  'Recent cases on this Mac, newest first: ID, label, state, role and the state and level of the last round, cost, time taken, the client that opened it and when. Shared by the Claude app and Claude Code, so a chat that lost a result can find it.',
  { count: z.number().int().min(1).max(100).optional().describe('How many (default 20).') },
  {},
  async ({ count }) => cases.list(count || 20));
