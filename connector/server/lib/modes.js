// The switch (build brief, Revision 5): Off sends nothing; On works at the standard depth, Power at the full depth. The
// switch alone sets the depth: no tool has a depth input. Each round takes the state of the switch when it is started (the
// case opened, the challenge added), also while it waits its turn; Off sends nothing. The helper turns that state into the
// level of the settings and says which level went (helper/Gate.swift).
export const MODES = ['off', 'on', 'power'];
export const isOn = (m) => m === 'on' || m === 'power';
export const modeShort = (m) => (m === 'power' ? 'Power' : m === 'on' ? 'On' : 'Off');
export const modeMeaning = (m) => (m === 'power' ? 'POWER (full depth)' : m === 'on' ? 'ON (standard depth)' : 'OFF (nothing is sent to Google)');
// The thinking level of a role in a mode, from the settings; null in Off.
export function levelFor(s, role, mode) {
  const l = (s && s.levels) || {};
  if (mode === 'on') return role === 'code' ? l.code_on : l.advisor_on;
  if (mode === 'power') return role === 'code' ? l.code_power : l.advisor_power;
  return null;
}
// "On, medium": the state and the level a round went with, for the replies, the log and Claude's footer.
export const stateLevel = (mode, level) => `${modeShort(mode)}, ${level || '?'}`;

// ---- First values for the estimate and the usual time ---------------------------------------------------------------------
// Taken from the rounds measured while the connector was tried out, on 21 to 23 December 2026. They stand until this Mac
// has measured LEARN_AFTER rounds of the same role, switch and kind; then "usually" is the median of the last LEARN_FROM
// (lib/cases.js). "Up to" is never lower than the figure here: the most seen so far includes what was seen before this
// Mac measured anything.
//
//   reply  tokens of the reply with its thinking, billed as output
//   again  what Google bills as input beyond what was sent, as a share of what was sent and written together. Measured:
//          two long first rounds at Power were billed 7 and 14 times the input counted before sending; no round at On was
//          billed beyond its input and the pictures of its pages. The cause is a guess: that Google worked on the two in
//          several passes, each reading the input again with all that was written before it. Google describes such billing
//          for replies allowed to pass 65,536 tokens, which the connector never asks for (its page "Long decode", read on
//          24 December 2026). 0: billed as sent.
//   secs   the time from the sending to the reply
const USUAL = {
  first: { advisor: { on: { reply: 4_000, again: 0, secs: 50 }, power: { reply: 38_000, again: 1, secs: 580 } }, code: { on: { reply: 20_000, again: 0, secs: 130 }, power: { reply: 20_000, again: 0, secs: 150 } } },
  challenge: { on: { reply: 10_000, again: 0, secs: 110 }, power: { reply: 29_000, again: 0, secs: 280 } },
};
// The most seen in any round of a switch, whatever its role and kind: few rounds of each kind were measured.
const MOST = { on: { reply: 31_000, again: 0, secs: 340 }, power: { reply: 73_000, again: 1.4, secs: 760 } };
export function firstValues(role, mode, challenge = false) {
  const m = mode === 'power' ? 'power' : 'on';
  return { usual: challenge ? USUAL.challenge[m] : (USUAL.first[role] || USUAL.first.advisor)[m], most: MOST[m] };
}
// Google bills a little more than it counts before sending: the reply structure, and what it sets around the input.
export const ROUND_EXTRA = 376;
// The picture of one page or slide, in input tokens, as Google billed it; corrected from what it bills on this Mac.
export const PAGE_TOKENS = 532;
export const LEARN_AFTER = 3;
export const LEARN_FROM = 10;

// The time limit of a round at Google, in minutes: the case time limit of the settings, and twice that for a round in
// Power, which thinks far longer. A round stopped at the limit is charged for what Google did until then.
export const limitMinutes = (settings, mode) => (Number(settings && settings.case_minutes) || 15) * (mode === 'power' ? 2 : 1);
