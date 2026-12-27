// Set-up shared by the tools: the folders, the access log, the settings as the signed helper gives them, the self-check
// record, and which client this copy serves.
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { VERSION, DISPLAY_NAME, homeDir, dataDir, testSetting, TEST_MODE } from '../lib/config.js';
import { makeLogger, stamp } from '../lib/log.js';
import { ask, NoAnswer, GoogleError, Refused } from '../lib/helper.js';
import { UserError } from '../lib/text.js';

export const HOME = homeDir();
export const DATA = dataDir(HOME);
try { fs.mkdirSync(DATA, { recursive: true, mode: 0o700 }); fs.chmodSync(DATA, 0o700); } catch { /* reported by status */ }

const logger = makeLogger(path.join(DATA, 'logs'));
export const log = (kind, target = '', detail = '') => logger.log(kind, target, detail);
export { logger, VERSION, DISPLAY_NAME, UserError, NoAnswer, GoogleError, Refused, ask, TEST_MODE };

// ---- Settings, as the helper gives them --------------------------------------------------------------------------------
// The helper reads the settings file, compares it with the fingerprint it keeps in the Keychain, and hands over the
// settings in force, the mode, whether a key is stored (never the key), the spend of this month and any wait Google asked
// for. `offer`: when the file was changed outside the connector, the helper also opens the window that asks about it.
export const current = (offer = false) => ask('state', { offer });

// Which client this copy of the connector serves, as the helper sees the program that started it, and the helper's own
// identity (the hash of its code, which the self-check record names). Both are looked at once: neither changes.
let clientName = ''; let sealSeen = '';
async function aboutOnce() {
  if (clientName) return;
  const a = await ask('about'); clientName = a.client || 'unknown'; sealSeen = a.seal || '';
}
export async function client() {
  try { await aboutOnce(); } catch { return 'unknown'; }
  return clientName;
}
export async function helperSeal() {
  try { await aboutOnce(); } catch { return ''; }
  return sealSeen;
}

// ---- The self-check record -----------------------------------------------------------------------------------------------
// Until the self-check has passed on this Mac for this version, the helper sends nothing to Google (it reads this record
// itself, before every request). The record is an ordinary file, on purpose: it protects against a copy that does not
// work, not against someone. Whoever writes it by hand gains only that a broken copy may send; the mode, the key, the
// cap and the shape of every request are the helper's and do not depend on it.
export const GATE_ON = testSetting('ADVISOR_GATE') !== 'off';
const CHECK_FILE = path.join(DATA, 'self-check.json');
export function selfCheckRecord() { try { return JSON.parse(fs.readFileSync(CHECK_FILE, 'utf8')); } catch { return null; } }
// The pass must be by this very copy of the helper (seal: its identity, from helperSeal()). A pass by a test build, or by
// another signing of the same version, does not count: the helper itself makes the same check before it sends.
export function checkedHere(seal) {
  if (!GATE_ON) return true;
  const r = selfCheckRecord();
  return Boolean(r && r.passed && r.version === VERSION && r.host === os.hostname() && seal && r.helper === seal);
}
// A pass recorded for this version on this Mac, but by another copy of the helper.
export function passedByOtherCopy(seal) {
  const r = selfCheckRecord();
  return Boolean(GATE_ON && r && r.passed && r.version === VERSION && r.host === os.hostname() && !(seal && r.helper === seal));
}
// helper: the identity of the helper serving this copy when the self-check ended ('' when it could not be reached, as for a
// test build, whose helper works only in the self-test mode); signed: whether that helper carried the owner's signature.
export function recordSelfCheck(rec) {
  const t = `${CHECK_FILE}.${process.pid}.tmp`;
  fs.writeFileSync(t, `${JSON.stringify({ ...rec, version: VERSION, host: os.hostname(), when: stamp() }, null, 2)}\n`);
  fs.renameSync(t, CHECK_FILE);
}

// ---- What a tool that would send anything to Google checks first ---------------------------------------------------------
// The same checks are made again by the helper right before it sends; these give Claude the reason at once.
export async function admit({ sending = true } = {}) {
  const st = await current(true);
  // The Keychain is closed: a wait, not a fault. No window helps, and nothing is missing. A change of mode needs only the
  // settings: the switch can be turned off also while the key or the running total cannot be read.
  const unread = st.unread || [];
  if (sending ? unread.length : unread.includes('settings')) {
    const until = st.closed !== 'locked' ? ' Try again in a moment.' : ' The user unlocks this Mac, at the Mac; then call this tool again.';
    throw new Refused(`${sending ? 'Nothing was sent to Google' : 'The mode was not changed'}: ${st.problem}${until} The switch then has its saved position again. Do not ask the user to enter the key or the settings again.`, 'locked');
  }
  // No window can be answered while the Mac's screen is locked: whoever is told to use one is told that too.
  const locked = st.mac_locked ? ' This Mac is locked just now, and no window can be answered there: the user does it at the Mac, once it is unlocked.' : '';
  if (st.state === 'changed') throw new Refused(`The connector has stopped: its settings file was changed outside the connector (${st.problem}). ${locked ? `The user has to accept the file as it is or undo the change, in a window on this Mac.${locked} Call this tool again then: it shows the window. Until it is answered` : 'A window on this Mac asks the user whether to accept the file as it is or to undo the change. Tell the user to answer it there; until then'} nothing is sent to Google.`, 'settings');
  if (st.state === 'unconfirmed') throw new Refused(`The connector has stopped: ${st.problem}. Ask the user to open the settings window (advisor_open_settings), check every page and click Save; until then nothing is sent to Google.${locked}`, 'settings');
  if (st.state !== 'ok') throw new Refused(`The connector has stopped: ${st.problem}`, 'settings');
  if (!sending) return st;
  if (st.mode !== 'on' && st.mode !== 'power') throw new Refused(`${DISPLAY_NAME} is switched OFF on this Mac, so nothing is sent to Google. Only the user switches it on: by a click in the menu bar, or by asking in a chat ("Gemini on", "Gemini power"), which calls advisor_set_mode. Tell the user Gemini was not consulted because it is switched off.`, 'off');
  if (!st.key_stored) throw new Refused('No Google key is stored on this Mac, so nothing can be sent to Google. The user enters the key in the connector\'s settings window (advisor_open_settings), never in a chat.' + locked, 'nokey');
  if (!checkedHere(await helperSeal())) throw new Refused(`The connector has not passed its self-check on this Mac for version ${VERSION}, so it sends nothing to Google. Run advisor_status with self_check set to true: it works on a stand-in of Google inside the connector's own folder, reaches nothing outside it and takes about four minutes.`, 'selfcheck');
  if (st.spend && st.spend.reached) throw new Refused(`The monthly cap is reached (${st.spend.text}), so no new case or challenge round is sent until the 1st of next month. Finished results can still be collected. Only the user can raise the cap, in the settings window.${locked}`, 'cap');
  return st;
}

export function fmtAgo(iso) {
  if (!iso) return 'never';
  const ms = Date.now() - new Date(iso).getTime();
  const d = Math.floor(ms / 86_400_000); const h = Math.floor(ms / 3_600_000);
  return d >= 1 ? `${d} day(s) ago` : h >= 1 ? `${h} hour(s) ago` : `${Math.max(1, Math.round(ms / 60_000))} minute(s) ago`;
}
