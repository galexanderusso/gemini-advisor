// Where documents may be read from. A document is named as Mac Files, Tresorit Files or Box Drive show it:
//   "~/Documents/...", "~/Desktop/...", "~/Downloads/...", "iCloud Drive/...", "Box Drive/...",
//   "Tresorit/<tresor>/..." (or "Tresorit:<tresor>/..."), or a full path inside one of those places.
// Refused whatever is asked: anything outside those places, the connector's own folders, the closed folders of the
// settings, password stores and key files, hidden files and folders, and the Library (but for iCloud Drive and Box Drive).
// This guards credentials and key stores; no business matter is closed by the program.
import fs from 'node:fs';
import path from 'node:path';
import { fold, UserError, shown } from './text.js';
import { findBoxDrive, tresoritRoot, iCloudRoot, expandHome } from './config.js';

export function resolvePlace(p, home) {
  const s = String(p || '').trim();
  if (!s) throw new UserError('No path was given.');
  if (/[\u0000]/.test(s)) throw new UserError('That path holds a character that is not allowed.');
  let m;
  if ((m = /^box(?: drive)?\/(.*)$/i.exec(s))) {
    const box = findBoxDrive(home);
    if (!box) throw new UserError('Box Drive is not set up on this Mac.');
    return { abs: path.join(box, m[1]), where: 'Box Drive' };
  }
  if ((m = /^icloud(?: drive)?\/(.*)$/i.exec(s))) return { abs: path.join(iCloudRoot(home), m[1]), where: 'iCloud Drive' };
  if ((m = /^tresorit(?::\/?|\/)(.*)$/i.exec(s))) return { abs: path.join(tresoritRoot(home), m[1]), where: 'Tresorit' };
  if (s === '~' || s.startsWith('~/')) return { abs: path.resolve(expandHome(s, home)), where: '' };
  if (s.startsWith('/')) return { abs: path.resolve(s), where: '' };
  throw new UserError(`"${shown(s)}" is not a path the connector understands. Give it as ~/Documents/..., iCloud Drive/..., Box Drive/... or Tresorit/<tresor>/... (as Tresorit Files shows it).`);
}

// The places a document may come from: those Mac Files reaches, Tresorit and Box Drive.
export function places(home) {
  const out = [['Documents', path.join(home, 'Documents')], ['Desktop', path.join(home, 'Desktop')], ['Downloads', path.join(home, 'Downloads')], ['iCloud Drive', iCloudRoot(home)], ['Tresorit', tresoritRoot(home)]];
  const box = findBoxDrive(home);
  if (box) out.push(['Box Drive', box]);
  return out.map(([n, p]) => [n, realPath(p)]);
}

// The closed folders of the settings as full paths (an entry for a Box Drive that is not on this Mac is left out).
export function closedPaths(list, home) {
  const out = [];
  for (const c of list || []) { try { out.push(realPath(resolvePlace(c, home).abs)); } catch { /* checked in the window */ } }
  return out;
}

// Password stores and key files, by name or by kind. Refused even when they sit in an open place.
const SECRET_ENDINGS = /\.(kdbx|kdb|1pif|1pux|opvault|agilekeychain|psafe3|keychain|keychain-db|p12|pfx|pem|key|keystore|jks|gpg|pgp|asc|ovpn|ppk|cer|crt|der|p7b|p8|p7s|sst|mobileprovision|provisionprofile|wallet|age|kwallet)$/i;
const SECRET_NAMES = /^(id_(rsa|dsa|ecdsa|ed25519)(\.pub)?|known_hosts|authorized_keys|wallet\.dat|keystore|credentials(\.json)?|\.env(\..*)?|secrets?\.(json|ya?ml|txt)|.*(password|passwort|senha|contrase(n|ñ)a)s?.*\.(csv|txt|xlsx?|numbers|json))$/i;
const SECRET_FOLDERS = /^(\.ssh|\.gnupg|\.aws|\.config|keychains|1password|keepass(xc)?|bitwarden|lastpass|dashlane|enpass)$/i;

const under = (a, b) => a === b || a.startsWith(b + path.sep);
const canon = (p) => fold(p).normalize('NFC');

// The reason a path may never be used, or ''. `abs` is the path with links resolved, where it exists.
export function pathRefusal(abs, { home, data, closed, own = [] }) {
  const parts = abs.split(path.sep).filter(Boolean);
  if (data && under(canon(abs), canon(realPath(data)))) return 'it is in the connector\'s own folder';
  for (const o of own) if (o && under(canon(abs), canon(realPath(o)))) return 'it is in a folder of the connector (its archive or its program)';
  for (const c of closed) if (under(canon(abs), canon(c))) return 'it is in a closed folder of the settings';
  if (parts.some((x) => SECRET_FOLDERS.test(x))) return 'it is in a folder of passwords or keys';
  if (SECRET_ENDINGS.test(abs) || SECRET_NAMES.test(path.basename(abs))) return 'it is a password store or a key file';
  const place = places(home).find(([, p]) => under(abs, p));
  if (!place) return 'it is outside the places a document may come from (Documents, Desktop, Downloads, iCloud Drive, Box Drive, Tresorit)';
  const rel = path.relative(place[1], abs);
  if (rel.split(path.sep).some((x) => x.startsWith('.'))) return 'it is hidden, or in a hidden folder';
  return '';
}
// Resolves links in the part of the path that exists, so that a link cannot lead into a closed folder.
export function realPath(abs) {
  const rest = [];
  let cur = abs;
  for (;;) {
    try { return path.join(fs.realpathSync.native(cur), ...rest.reverse()); } catch { /* not there yet */ }
    const up = path.dirname(cur);
    if (up === cur) return abs;
    rest.push(path.basename(cur));
    cur = up;
  }
}
// How a path is shown back: as the user would write it.
export function shownPath(abs, home) {
  for (const [n, p] of places(home)) if (under(abs, p)) return n === 'Documents' || n === 'Desktop' || n === 'Downloads' ? `~/${path.relative(home, abs)}` : `${n}/${path.relative(p, abs)}`;
  return abs.startsWith(home + path.sep) ? `~/${path.relative(home, abs)}` : abs;
}
