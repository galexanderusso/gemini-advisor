// Configuration: the version, the names, the home folder and the connector's own data folder.
// Everything specific to a user lives in the settings of each Mac (read and kept by the signed helper), never here.
import os from 'node:os';
import path from 'node:path';
import fs from 'node:fs';

export const VERSION = '1.0.0';

// ---- Names ------------------------------------------------------------------------------------------------------
// The label shown to people. It may change: a rename is this one line (and the manifest's display_name).
export const DISPLAY_NAME = 'Gemini Advisor';
// The internal identifier: tool prefix, data folder, lock names. It never changes with the label.
export const ID = 'advisor';
export const TOOL_PREFIX = 'advisor_';
export const DATA_FOLDER_NAME = 'AdvisorConnector';

export function clean(v) {
  if (v == null) return '';
  const s = String(v).trim();
  if (!s || s.startsWith('${')) return '';
  return s;
}

// ---- Test mode ----------------------------------------------------------------------------------------------------
// The stand-ins (the windows on the Mac, the Keychain, Google itself) and the test settings are honoured only while the
// connector runs on the made-up home folder and data folder of one self-check or test run:
// <...>/self-check-runs/<run>/home and <...>/self-check-runs/<run>/data. On a real home folder they are ignored, so
// nothing able to change the environment of Claude's helper can make a window answer itself or send the connector to
// another server.
function realish(p) {
  const rest = [];
  let cur = path.resolve(p);
  for (;;) {
    try { return path.join(fs.realpathSync.native(cur), ...rest.reverse()); } catch { /* not there */ }
    const up = path.dirname(cur);
    if (up === cur) return path.resolve(p);
    rest.push(path.basename(cur));
    cur = up;
  }
}
function runOf(p) {
  const parts = realish(p).split(path.sep);
  const i = parts.lastIndexOf('self-check-runs');
  return i > 0 && i === parts.length - 3 ? parts.slice(0, i + 2).join(path.sep) : '';
}
export const TEST_MODE = (() => {
  const h = clean(process.env.ADVISOR_HOME); const d = clean(process.env.ADVISOR_DATA_DIR);
  if (!h || !d) return false;
  const rh = runOf(h);
  return Boolean(rh) && rh === runOf(d) && path.basename(realish(h)) === 'home';
})();
// The folder of the run in test mode, else ''. The stand-ins are files in its folder stand-ins/.
export const TEST_RUN = TEST_MODE ? runOf(clean(process.env.ADVISOR_HOME)) : '';
export const testSetting = (name) => (TEST_MODE ? clean(process.env[name]) : '');
export const testNumber = (name, otherwise) => { const n = Number(testSetting(name)); return Number.isFinite(n) && n > 0 ? n : otherwise; };

export function expandHome(p, home) {
  if (p === '~') return home;
  if (p.startsWith('~/')) return path.join(home, p.slice(2));
  return p;
}

// The home folder. ADVISOR_HOME exists for the self-check and the tests only, which run on made-up folders.
export function homeDir() {
  const c = TEST_MODE ? clean(process.env.ADVISOR_HOME) : '';
  return c ? path.resolve(c) : os.homedir();
}
// The connector's own folder: settings, access log, cases, spend, self-check record. On this Mac's own disk.
export function dataDir(home) {
  const c = TEST_MODE ? clean(process.env.ADVISOR_DATA_DIR) : '';
  return c ? path.resolve(expandHome(c, home)) : path.join(home, DATA_FOLDER_NAME);
}

// Box Drive's folder under Library/CloudStorage, if Box Drive is set up on this Mac ("Box-Box" as a rule).
export function findBoxDrive(home) {
  const cs = path.join(home, 'Library', 'CloudStorage');
  let names = [];
  try { names = fs.readdirSync(cs); } catch { return ''; }
  const hit = names.filter((n) => /^box(-|$)/i.test(n)).sort()[0];
  return hit ? path.join(cs, hit) : '';
}
// iCloud Drive's folder, as Mac Files names it ("iCloud Drive/...").
export const iCloudRoot = (home) => path.join(home, 'Library', 'Mobile Documents', 'com~apple~CloudDocs');
// The Tresorit folder as Tresorit Files shows it: paths are relative to it ("Tresor name/folder/file").
export const tresoritRoot = (home) => path.join(home, 'Tresors');
