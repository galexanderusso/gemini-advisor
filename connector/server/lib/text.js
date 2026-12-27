// Small shared pieces: the error a user is shown, text folded for comparison, figures written out.
export class UserError extends Error {}

export function fold(s) {
  // Accents, and the characters that are not seen and can sit inside a word, are taken out before comparing (the same
  // rule as helper/Base.swift).
  return String(s == null ? '' : s).normalize('NFKD').replace(/[\u0300-\u036f\p{Cf}\u034f\u115f\u1160\u17b4\u17b5\u180b-\u180f\u2800\u3164\ufe00-\ufe0f\uffa0\u{e0100}-\u{e01ef}]/gu, '').toLowerCase();
}
// A name shown in a reply: control characters escaped, never acted on.
export const shown = (s) => (/[\u0000-\u001f\u007f\u2028\u2029]/.test(String(s)) ? JSON.stringify(String(s)) : String(s));
export const plural = (n, one, many = `${one}s`) => `${n} ${n === 1 ? one : many}`;
export const int = (n) => (Number.isFinite(Number(n)) ? Math.round(Number(n)).toLocaleString('en-GB') : String(n));
// An amount of money: 2 decimals, 4 below one cent so that a small round is not shown as nothing.
export const amount = (n) => { const v = Number(n); if (!Number.isFinite(v)) return String(n); return v.toLocaleString('en-GB', { minimumFractionDigits: 2, maximumFractionDigits: v !== 0 && Math.abs(v) < 0.01 ? 4 : 2 }); };
export const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
export const secs = (ms) => { const s = Math.round(ms / 1000); return s >= 120 ? `${Math.floor(s / 60)} min ${s % 60} s` : `${s} s`; };
