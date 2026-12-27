// Cases: opened by a tool, sent to Google in the background, collected, challenged, cancelled.
//
// Google's background mode (the owner's decision of 21 December 2026, notes/advisor-decision-2026-12-21-background-mode.md):
// each round is sent once with `background` on, so Google works on it by itself and keeps it until collected; the
// connector asks for it by its ID, and deletes it at Google right after collecting it (and after a cancel). A case
// survives the Mac sleeping and Claude quitting: it is collected afterwards, and never sent again.
//
// Both clients on a Mac, and every copy of the connector, share the cases: one folder per case in the data folder, its
// record changed under a lock of its own, and the choice of what to send next under one lock shared by all copies, so
// that at most two rounds run at Google at once and none is sent twice. The spend count is the helper's.
import fs from 'node:fs';
import fsp from 'node:fs/promises';
import path from 'node:path';
import crypto from 'node:crypto';
import { makeLock } from './lock.js';
import { UserError, shown, int, amount, secs, plural } from './text.js';
import { testNumber } from './config.js';
import { firstParts, roundInput, challengeText, sizeOf, PHOTO_TOKENS, textTokens, requestBytes, replyText, replySteps, readable, marked, MIN_ANSWER, STANDING, STANDING_VERSION, ANSWER_SCHEMA, CHALLENGE_SCHEMA, MAX_REQUEST_BYTES, REPLY_ROOM, howSent } from './request.js';
import { caseFolder, archiveSent, archiveReply, archiveNote } from './archive.js';
import { isOn, modeShort, levelFor, stateLevel, firstValues, ROUND_EXTRA, PAGE_TOKENS, limitMinutes, LEARN_AFTER, LEARN_FROM } from './modes.js';

const RUNNING_AT_ONCE = 2;
const FINAL = new Set(['done', 'failed', 'cancelled']);
const COUNT_MARGIN = 0.05; // Google's count and the connector's own differ by less than this without a cause to look for
const TICK_MS = testNumber('ADVISOR_TICK_MS', 3000);
const POLL_MS = testNumber('ADVISOR_POLL_MS', 6000);
const MINUTE_MS = testNumber('ADVISOR_MINUTE_MS', 60_000); // shorter in the self-check, for the time limit

export function makeCases({ DATA, HOME, ask, log, client, settingsNow, settingsKnown = () => (settingsNow() || {}).settings, refresh = async () => {} }) {
  const ROOT = path.join(DATA, 'cases');
  const ACTIVE = path.join(ROOT, 'active');
  fs.mkdirSync(ACTIVE, { recursive: true, mode: 0o700 });
  const schedule = makeLock(path.join(ROOT, 'schedule.lock'), { staleMs: 180_000, onNote: (m) => log('NOTE', '', m) });
  const dirOf = (id) => path.join(ROOT, id);
  const validId = (id) => /^c\d{8}-\d{6}-[0-9a-f]{6}$/.test(String(id || ''));

  // The settings for a round already at Google: read once more if this copy has not seen them yet.
  const settingsFor = async () => { if (!settingsKnown()) await refresh().catch(() => {}); return settingsKnown(); };

  // ---- The record of a case ----------------------------------------------------------------------------------------------
  const readCase = (id) => { try { return JSON.parse(fs.readFileSync(path.join(dirOf(id), 'case.json'), 'utf8')); } catch { return null; } };
  function writeCase(c) {
    const f = path.join(dirOf(c.id), 'case.json'); const t = `${f}.${process.pid}.${crypto.randomBytes(3).toString('hex')}.tmp`;
    fs.writeFileSync(t, `${JSON.stringify(c, null, 1)}\n`, { mode: 0o600 }); fs.renameSync(t, f);
    const marker = path.join(ACTIVE, c.id);
    if (c.rounds.every((r) => FINAL.has(r.state) && (r.deleted || !r.interaction_id))) fs.rmSync(marker, { force: true });
    else if (!fs.existsSync(marker)) fs.writeFileSync(marker, '', { mode: 0o600 });
  }
  // Changes a case under its own lock, reading it afresh first: `fn` gets the record and changes it.
  async function change(id, what, fn) {
    const lock = makeLock(path.join(dirOf(id), 'case.lock'), { staleMs: 120_000 });
    const release = await lock.take(what);
    try { const c = readCase(id); if (!c) throw new UserError(`No case ${id} on this Mac.`); const out = await fn(c); writeCase(c); return out; } finally { if (release) await release(); }
  }
  const frozen = (id) => JSON.parse(fs.readFileSync(path.join(dirOf(id), 'input.json'), 'utf8'));
  const rawReply = (id, n) => { try { return JSON.parse(fs.readFileSync(path.join(dirOf(id), `round-${n}-reply.json`), 'utf8')); } catch { return null; } };

  // ---- Opening a case ------------------------------------------------------------------------------------------------------
  // Reads the documents (within the tool's time), freezes what will be sent, and queues the first round. Returns at once.
  // The level is the switch's (Revision 5): the state of the switch now (On or Power) stays with the round, also while it
  // waits its turn; the helper turns it into the level of the settings and says which level went (send, below).
  async function open({ kind, question, caseFile, docs, role, label, readDocs, st, budgetMs = 6500 }) {
    const s = st.settings;
    const model = role === 'code' ? s.code_model : s.advisor_model;
    const mode = st.mode; const level = levelFor(s, role, mode);
    const price = (s.prices || []).find((p) => p.model === model);
    if (!model) throw new UserError(`No ${role === 'code' ? 'code' : 'advisor'} model is set in the settings of this Mac. The user sets it in the settings window.`);
    if (!price) throw new UserError(`The settings of this Mac have no price for the model ${model}, so its cost could not be counted. The user adds it to the price table in the settings window. Nothing was sent.`);
    const now = new Date();
    const id = `c${now.toISOString().slice(0, 10).replaceAll('-', '')}-${now.toTimeString().slice(0, 8).replaceAll(':', '')}-${crypto.randomBytes(3).toString('hex')}`;
    const c = { id, kind, label: String(label || '').slice(0, 80) || 'case', role, model, mode, level, created: now.toISOString(), client: await client(), pid: process.pid,
      question, case_file: caseFile || '', standing_version: STANDING_VERSION, documents: [], estimate: null, archive: '', rounds: [{ n: 1, type: kind === 'direct' ? 'direct' : 'first', state: 'preparing', model, mode, level }] };
    fs.mkdirSync(dirOf(id), { recursive: true, mode: 0o700 });
    writeCase(c);
    log('CASE', id, `opened by ${c.client}: "${c.label}", ${kind}, role ${role}, ${stateLevel(mode, level)}, model ${model}, ${docs.length} document(s)`);
    const work = prepare(c, readDocs, price);
    const done = await Promise.race([work.then(() => true, () => true), new Promise((r) => setTimeout(() => r(false), budgetMs).unref())]);
    const now2 = readCase(id);
    if (!done) return `Case ${id} opened ("${shown(c.label)}"). The documents are still being read; nothing is sent until they are. Call advisor_collect with case_id "${id}" for the size, the estimated cost and the state. Level: ${stateLevel(mode, level)}. How long: ${timeWords(role, mode)}`;
    const r1 = now2.rounds[0];
    if (r1.state === 'failed') throw new UserError(`${r1.error} (case ${id}; nothing was sent to Google.)`);
    kick();
    const e = now2.estimate;
    return [`Case ${id} opened ("${shown(now2.label)}"): ${kind === 'direct' ? 'the user\'s question, word for word' : `role ${role}`}, model ${model}. Level: ${stateLevel(mode, level)} (set by the switch when the case was opened; it stays for this round, and a later challenge round takes the switch of its own moment).`,
      `Documents: ${now2.documents.length ? now2.documents.map((d) => `${d.n}. ${d.name} (${howSent(d)}, ${sizeText(d.bytes)}, SHA-256 ${d.sha256})`).join('; ') : 'none'}.`,
      `Size: about ${int(e.input)} input tokens by the connector's own estimate (the text, and the pictures of the pages of files; Google counts them too before sending). ${estimateWords(e)}`,
      `How long: ${timeWords(role, mode)}`,
      `It is being sent to Google in the background (at most two cases run at once; others wait their turn). Collect it with advisor_collect, case_id "${id}": each call waits up to 45 seconds, and gives the time so far while it runs.`].join('\n');
  }
  const REDELETE_MS = testNumber('ADVISOR_REDELETE_MS', 5 * 60_000); // a deletion at Google that failed is tried again after this
  const PREPARE_MS = testNumber('ADVISOR_PREPARE_MS', 0); // only in a self-check: documents that take long to read
  async function prepare(c, readDocs, price) {
    try {
      if (PREPARE_MS) await new Promise((ok) => setTimeout(ok, PREPARE_MS));
      const docs = await readDocs();
      const parts = firstParts({ docs, caseFile: c.case_file, question: c.question, direct: c.kind === 'direct' });
      if (requestBytes(parts) > MAX_REQUEST_BYTES) throw new UserError(`The case is ${int(requestBytes(parts) / 1048576)} MB as it would travel; Google takes at most 100 MB in one request. Nothing was sent. Give fewer or smaller documents.`);
      const size = sizeOf({ docs, caseFile: c.case_file, question: c.question }, pageTokens());
      const est = { ...costed(size.input, toExpect(c.role, c.mode), price), size };
      // The text of a PDF's pages is left out here: refused without Google's count only where the rest alone is too large.
      const least = size.input - size.native;
      if (least > price.context - REPLY_ROOM) throw new UserError(`The case is too large for the model: about ${int(least)} input tokens by estimate, and ${c.model} takes ${int(price.context)} tokens for question and reply together (${int(REPLY_ROOM)} are kept for the reply). Nothing was sent and nothing was cut. Give fewer documents, or split the case.`);
      fs.writeFileSync(path.join(dirOf(c.id), 'input.json'), JSON.stringify({ first: parts, docs: docs.map(({ data, text, part, ...d }) => d) }), { mode: 0o600 });
      fs.writeFileSync(path.join(dirOf(c.id), 'documents.json'), JSON.stringify(docs), { mode: 0o600 });
      let still = true;
      await change(c.id, 'prepared', (k) => {
        // Cancelled (or given up) while the documents were read: it stays so, and nothing is sent.
        if (k.rounds[0].state !== 'preparing') { still = false; return; }
        k.documents = docs.map((d) => ({ n: d.n, name: d.name, source: d.source, kind: d.kind, label: d.label || undefined, mime: d.kind === 'office' ? d.mime : undefined, bytes: d.bytes, sha256: d.sha256, pages: d.pages || undefined, slides: d.slides || undefined, read_as: d.read || undefined, added: d.added || undefined, added_chars: d.part_chars || undefined, added_failed: d.added_failed || undefined }));
        k.estimate = est;
        k.rounds[0].state = 'queued'; k.rounds[0].queued_at = new Date().toISOString(); k.rounds[0].estimate_usd = est.usd;
      });
      if (!still) { log('CASE', c.id, 'documents read, but the case was cancelled meanwhile; nothing is sent'); return; }
      // One line for each document: a line of the log is cut at 600 characters, and what was added to a document must be in it.
      for (const d of docs) log('CASE', c.id, `document ${d.n}: ${d.name} ${howSent(d, false)} ${d.bytes} bytes sha256 ${d.sha256}${d.added ? ` (${d.added})` : ''}`);
      log('CASE', c.id, `ready: ${docs.length ? `${docs.length} document(s), each in its own line above` : 'no documents'}; estimate ${int(est.input)} input tokens, ${estimateShort(est)} USD`);
      kick();
    } catch (e) {
      const why = e instanceof UserError ? e.message : `the documents could not be prepared (${e.message})`;
      await change(c.id, 'not prepared', (k) => { k.rounds[0].state = 'failed'; k.rounds[0].error = why; k.rounds[0].finished_at = new Date().toISOString(); }).catch(() => {});
      log('REFUSED', c.id, why);
      throw e;
    }
  }

  // ---- A challenge round ----------------------------------------------------------------------------------------------------
  async function challenge(id, position, st) {
    if (!validId(id)) throw new UserError('That is not a case ID of this connector.');
    const limit = st.settings.challenge_rounds;
    const out = await change(id, 'challenge', (c) => {
      if (c.kind === 'direct') throw new UserError('A direct question (advisor_ask_direct) has no challenge round. Open a case with advisor_start_case to challenge Gemini.');
      const last = c.rounds[c.rounds.length - 1];
      if (!FINAL.has(last.state)) throw new UserError(`Round ${last.n} of case ${id} is still ${last.state}. Collect it first (advisor_collect).`);
      if (last.no_answer) throw new UserError(`Round ${last.n} of case ${id} ended failed: ${last.error}. There is nothing to challenge, and nothing was sent. ${last.n === 1 ? 'A challenge round is never the way to get a first answer: it shows Gemini your position, and the first round is no longer blind. Open a new case with advisor_start_case instead (it is charged again).' : 'The earlier reply of this case stands as it was. Settle the open points against the sources, or open a new case with advisor_start_case (it starts blind, and is charged again).'}`);
      if (last.state !== 'done') throw new UserError(`Round ${last.n} of case ${id} ended ${last.state}${last.error ? ` (${last.error})` : ''}: there is no reply to challenge. Open a new case instead.`);
      const used = c.rounds.length - 1;
      if (used >= limit) throw new UserError(`Case ${id} has had ${plural(used, 'challenge round')}, the most the settings of this Mac allow (${limit}). No further round was sent. Settle the remaining points against the sources.`);
      const r = { n: c.rounds.length + 1, type: 'challenge', state: 'queued', model: c.model, mode: st.mode, level: levelFor(st.settings, c.role, st.mode), queued_at: new Date().toISOString(), challenge: challengeText(position, used + 1, limit) };
      // The round's own estimate: what will be sent (sentIn), and the reply of a challenge round.
      const price = (st.settings.prices || []).find((p) => p.model === c.model);
      c.rounds.push(r);
      if (price) { r.estimate = costed(sentIn(c, r.n), toExpect(c.role, r.mode, true), price); r.estimate_usd = r.estimate.usd; }
      return { r, c };
    });
    const e = out.r.estimate;
    log('ROUND', id, `challenge round ${out.r.n - 1} of ${limit} queued by ${await client()}; ${e ? `estimate ${int(e.input)} input tokens, ${estimateShort(e)} USD` : 'not estimated: the settings have no price for the model'}`);
    kick();
    return [`Challenge round ${out.r.n - 1} of at most ${limit} added to case ${id} ("${shown(out.c.label)}"): your position went in; no document was added. Level: ${stateLevel(out.r.mode, out.r.level)} (the switch's now; it stays for this round).`,
      e ? `Size: about ${int(e.input)} input tokens by the connector's own count (the case, the earlier replies with their thinking, and your position). ${estimateWords(e)}` : `Estimated cost: not given, because the settings of this Mac have no price for the model ${out.c.model}.`,
      `How long: ${timeWords(out.c.role, out.r.mode, true)}`,
      `It is being sent in the background with the case as it was. Collect it with advisor_collect, case_id "${id}".`].join('\n');
  }

  // ---- Sending: one lock for all copies, at most two running ------------------------------------------------------------------
  let ticking = false; let timer = null;
  function kick() { setTimeout(() => { tick().catch((e) => log('ERROR', 'cases', e.message)); }, 10).unref?.(); }
  function startTimer() { if (!timer) { timer = setInterval(() => { tick().catch((e) => log('ERROR', 'cases', e.message)); }, TICK_MS); timer.unref?.(); } }
  startTimer();
  const activeIds = () => { try { return fs.readdirSync(ACTIVE).filter(validId).sort(); } catch { return []; } };

  async function tick() {
    if (ticking) return; ticking = true;
    let release = null;
    try {
      const ids = activeIds(); if (!ids.length) return;
      release = await schedule.tryOnce('schedule'); if (!release) return;
      await refresh().catch(() => {});
      const all = ids.map(readCase).filter(Boolean);
      // A round left "sending" by a copy that stopped in the middle: it is not known whether Google received it, and it
      // is not sent again.
      // The helper's own record says whether it went, and Google's ID if it had one: with an ID the round is collected as
      // usual; never tried, it waits its turn again; tried without an ID, it is not sent again.
      for (const c of all) for (const r of c.rounds) if (r.state === 'sending' && !r.interaction_id && Date.now() - Date.parse(r.sending_since || 0) > 5 * 60_000) {
        let rec = null; try { rec = await ask('sent_lookup', { case_id: c.id, round: r.n }); } catch (e) { log('NOTE', c.id, `round ${r.n}: the record of rounds sent could not be read (${e.message}); looked at again later`); continue; }
        await change(c.id, 'stuck', (k) => {
          const x = k.rounds[r.n - 1]; if (x.state !== 'sending' || x.interaction_id) return;
          if (rec.interaction_id) { x.state = 'running'; x.interaction_id = rec.interaction_id; x.sent_ms = Date.parse(x.sending_since) || Date.now(); x.sent_at = new Date(x.sent_ms).toISOString(); }
          else if (!rec.tried) { x.state = 'queued'; }
          else { x.state = 'failed'; x.doubt = true; x.error = 'the copy of the connector that was sending this round stopped in the middle; it is not known whether Google received it, and it is not sent again'; x.finished_at = new Date().toISOString(); }
        });
        log('NOTE', c.id, `round ${r.n} left "sending" by a copy that stopped: ${rec.interaction_id ? `Google's ID ${rec.interaction_id} found; collected as usual` : rec.tried ? 'tried without an answer; not sent again' : 'never sent; it waits its turn again'}`);
        Object.assign(c, readCase(c.id));
      }
      // Copies that stopped while reading documents leave a case behind that will never be sent.
      for (const c of all) if (c.rounds[0].state === 'preparing' && ((c.pid !== process.pid && !alive(c.pid)) || Date.now() - Date.parse(c.created) > 20 * 60_000)) await change(c.id, 'abandoned', (k) => { if (k.rounds[0].state === 'preparing') { k.rounds[0].state = 'failed'; k.rounds[0].error = 'the copy of the connector that was reading the documents stopped before it had finished (Claude was closed or restarted); nothing was sent'; k.rounds[0].finished_at = new Date().toISOString(); } });
      const running = () => all.flatMap((c) => c.rounds).filter((r) => r.state === 'running' || r.state === 'sending').length;
      const queued = all.flatMap((c) => c.rounds.filter((r) => r.state === 'queued').map((r) => ({ c, r }))).sort((a, b) => String(a.r.queued_at).localeCompare(String(b.r.queued_at)));
      const st = settingsNow() || {};
      const mayGo = isOn(st.mode) && !(Number(st.wait_until_ms) > Date.now()); // the helper refuses anyway; this spares the asking
      for (const q of mayGo ? queued : []) {
        if (running() >= RUNNING_AT_ONCE) break;
        q.r.state = 'sending'; // counted at once, before the call
        await send(q.c.id, q.r.n);
        Object.assign(q.c, readCase(q.c.id) || q.c);
      }
      for (const c of all) for (const r of c.rounds) {
        const due = r.state === 'running' && Date.now() - (r.polled_ms || 0) >= POLL_MS;
        const cleanup = FINAL.has(r.state) && r.interaction_id && !r.deleted && Date.now() - (r.delete_tried_ms || 0) >= REDELETE_MS;
        if (due || cleanup) await poll(c.id, r.n).catch((e) => log('ERROR', c.id, `round ${r.n}: ${e.message}`));
      }
    } finally { if (release) await release(); ticking = false; }
  }
  const alive = (pid) => { try { process.kill(pid, 0); return true; } catch (e) { return e.code === 'EPERM'; } };

  async function send(id, n) {
    let c; let r;
    await change(id, 'send', (k) => { c = k; r = k.rounds[n - 1]; if (r.state !== 'queued') throw new Error('taken'); r.state = 'sending'; r.sending_since = new Date().toISOString(); }).catch(() => null);
    if (!r || r.state !== 'sending') return;
    const fin = (state, why) => change(id, state, (k) => { const x = k.rounds[n - 1]; x.state = state; x.error = why; x.finished_at = new Date().toISOString(); });
    let input;
    try {
      const f = frozen(id);
      const history = c.rounds.slice(0, n - 1).map((x) => ({ replySteps: replySteps(rawReply(id, x.n)), challenge: c.rounds[x.n] && c.rounds[x.n].challenge }));
      input = roundInput(f.first, history);
    } catch (e) { await fin('failed', `the case as it was frozen could not be read (${e.message}); nothing was sent`); return; }
    const schema = r.type === 'challenge' ? CHALLENGE_SCHEMA : ANSWER_SCHEMA;
    try {
      // The exact count first, for the first round: a case that does not fit the model is refused with the figures.
      if (n === 1) {
        const k = await ask('count', { role: c.role, model: c.model, system: STANDING, input });
        const ctx = ((settingsKnown() || {}).prices || []).find((p) => p.model === c.model);
        if (k.tokens == null) log('NOTE', id, `Google's counter did not answer (${k.why}); the connector's own estimate stands`);
        else await change(id, 'counted', (x) => { x.counted = k.tokens; });
        const own = c.estimate && c.estimate.size;
        // Worth a line only when pages are missing from Google's count, not for the few tokens by which two counts differ.
        if (own && own.pages && k.tokens != null && k.tokens < own.input * (1 - COUNT_MARGIN)) log('NOTE', id, `Google counted ${int(k.tokens)} input tokens, fewer than the text and the pictures of ${plural(own.pages, 'page')} come to by the connector's count (${int(own.input)}); the estimates go by the higher figure`);
        if (ctx && k.tokens != null && k.tokens > ctx.context - REPLY_ROOM) { await fin('failed', `the case is too large for the model: Google counted ${int(k.tokens)} input tokens, and ${c.model} takes ${int(ctx.context)} for question and reply together (${int(REPLY_ROOM)} are kept for the reply). Nothing was sent and nothing was cut`); log('REFUSED', id, `too large: ${k.tokens} tokens`); return; }
      }
      const sentMs = Date.now();
      const res = await ask('send', { case_id: id, round: n, role: c.role, model: c.model, mode: roundMode(c, r), system: STANDING, input, schema, client: await client(), label: c.label }, { send: true });
      // The level is the one the helper sent it with: the settings' level for the switch as it stood when the round was started.
      await change(id, 'sent', (x) => { const y = x.rounds[n - 1]; y.state = 'running'; y.interaction_id = res.interaction_id; y.sent_ms = sentMs; y.sent_at = new Date(sentMs).toISOString(); y.attempts = res.attempts; y.mode = res.mode; y.level = res.level; y.model = res.model || y.model; });
      r.mode = res.mode; r.level = res.level;
      log('SENT', id, `round ${n} (${r.type}) by ${c.client}: ${c.model} at ${res.level}, ${stateLevel(res.mode, res.level)}, "${c.label}"; Google's ID ${res.interaction_id}${res.attempts > 1 ? '; sent again once after a connection that failed before any reply' : ''}`);
      try { const dir = await caseFolder(c, await settingsFor(), HOME, DATA); await change(id, 'archive', (x) => { x.archive = dir; }); const docs = n === 1 ? JSON.parse(fs.readFileSync(path.join(dirOf(id), 'documents.json'), 'utf8')) : []; await archiveSent(dir, { ...c, archive: dir }, { ...r, sent_at: new Date().toISOString() }, res.sent, docs); } catch (e) { log('ERROR', id, `archive of what was sent: ${e.message}`); }
    } catch (e) {
      // No answer to the sending: Google may have taken the round. It is never sent again, so it is never charged twice.
      const why = (e && e.constructor && e.constructor.name === 'NoAnswer') || e.kind === 'doubt' ? `${e.message} It is not known whether Google received the round: it is not sent again, so it cannot be charged twice. If it did arrive, its cost may still show in Google's account. Ask again if the answer is needed.` : e.message;
      // Google refused before it took the round ("too many requests"), or asked to wait: the round waits its turn again.
      const fromGoogle = e.kind === 'wait' && e.status === 429;
      if ((e.kind === 'wait' && (!fromGoogle || (r.waits || 0) < 30)) || e.kind === 'locked') {
        await change(id, 'wait', (x) => { const y = x.rounds[n - 1]; y.state = 'queued'; if (fromGoogle) y.waits = (y.waits || 0) + 1; y.last_problem = why; });
        if (fromGoogle || e.kind === 'locked') log('WAIT', id, `round ${n}: ${why}`);
        return;
      }
      // Google refused a file of an Office kind (with an older model, say): nothing is converted silently.
      const office = (c.documents || []).filter((d) => d.kind === 'office');
      const refusedFile = office.length && e && e.constructor && e.constructor.name === 'GoogleError' && [400, 415].includes(e.status) && /mime|document|file|format|unsupported/i.test(e.message);
      await fin('failed', refusedFile ? `${why} The case holds ${office.length === 1 ? 'an Office file' : `${office.length} Office files`} sent as ${office.length === 1 ? 'a file' : 'files'} (${office.map((d) => `${d.n}. ${d.name}`).join('; ')}); if Google does not take that kind of file for the model set, open the case again with the document's text given instead, as { name, text }. Nothing was converted by the connector.` : why);
      if ((e && e.constructor && e.constructor.name === 'NoAnswer') || e.kind === 'doubt') await change(id, 'doubt', (x) => { x.rounds[n - 1].doubt = true; });
      log(e.kind === 'off' || e.kind === 'cap' || e.kind === 'nokey' || e.kind === 'selfcheck' ? 'REFUSED' : 'FAILED', id, `round ${n}: ${why}`);
    }
  }

  // ---- Collecting --------------------------------------------------------------------------------------------------------------
  // Looks at Google once for a running round; on a final state: the reply is kept and archived, the cost counted (by the
  // helper, once per round whoever asks), and the interaction deleted at Google.
  async function poll(id, n) {
    return change(id, 'collect', async (c) => {
      const r = c.rounds[n - 1];
      if (!r.interaction_id) return;
      if (FINAL.has(r.state)) { if (!r.deleted) await forget(c, r); return; }
      r.polled_ms = Date.now();
      let g;
      try { g = await ask('get', { interaction: r.interaction_id, model: r.model, case_id: id, round: n }); } catch (e) {
        if (e.status === 404 || e.code === 'not_found') { finish(c, r, 'failed', `Google no longer holds this round (it answered "not found"); it may have been deleted at Google or kept for less time than it ran`); return; }
        if (r.last_problem !== e.message) log('NOTE', id, `round ${n}: could not look at Google: ${e.message}`);
        r.last_problem = e.message;
        // Never given up for a problem on this side (offline, a locked Keychain, a lock): Google holds the round, and it is
        // collected and counted when the look works again.
        return;
      }
      // Not known (the settings are not in force, and this copy never saw them): the round is not stopped by a guess.
      const known = await settingsFor(); const limit = limitMinutes(known, roundMode(c, r)); const which = roundMode(c, r) === 'power' ? ' for a round in Power' : '';
      if (!['completed', 'incomplete', 'failed', 'cancelled', 'requires_continuation', 'requires_action'].includes(g.status)) {
        if (known && r.sent_ms && Date.now() - r.sent_ms > limit * MINUTE_MS && !r.cancel_asked) {
          try { await ask('cancel', { interaction: r.interaction_id }); r.cancel_asked = 'time limit'; log('CANCEL', id, `round ${n}: the time limit of ${limit} minutes${which} was reached at Google; cancelled`); } catch (e) { log('NOTE', id, `cancel at the time limit did not go through (${e.message}); tried again at the next look`); }
        }
        return;
      }
      fs.writeFileSync(path.join(dirOf(id), `round-${n}-reply.json`), JSON.stringify(g.raw), { mode: 0o600 });
      const u = g.usage || {};
      r.tokens = { input: u.input || 0, cached: u.cached || 0, output: u.output || 0, thought: u.thought || 0, total: u.total || 0, pictures: picturesIn(g.raw) };
      r.usd = g.charge ? g.charge.usd : 0; r.cap_cost = g.charge ? g.charge.text : '';
      r.secs = timeTaken(r.sent_ms, g.raw && g.raw.updated, Date.now());
      r.google_status = g.status;
      const text = replyText(g.raw);
      // A round Google ended as completed (or stopped early) whose reply holds no answer is a failure, never an empty
      // success: counted and charged once, kept, archived, deleted at Google and shown as it came, and never sent again.
      const early = g.status === 'incomplete' ? 'the reply reached its length limit' : g.status === 'requires_continuation' ? 'the reply reached the per-request output limit' : '';
      const size = g.status === 'completed' || early ? readable(text, r.type === 'challenge').size : MIN_ANSWER;
      if (size < MIN_ANSWER) { r.no_answer = true; finish(c, r, 'failed', `Google ${early ? `stopped the round early (${early})` : 'completed the round'}, but its reply holds no answer (${size === 1 ? '1 letter or digit' : `${size} letters and digits`} in all, after ${int(r.tokens.thought)} thinking tokens)${r.usd > 0 ? '. It was charged' : ''}`, 'no answer'); }
      else if (g.status === 'completed') finish(c, r, 'done', '', 'completed');
      else if (early) finish(c, r, 'done', '', `stopped early by Google (${early}); the text is what Google gave`);
      else if (g.status === 'cancelled') finish(c, r, r.cancel_asked === 'time limit' ? 'failed' : 'cancelled', r.cancel_asked === 'time limit' ? `the time limit${known ? ` of ${limit} minutes${which}` : ''} was reached; Google was told to stop` : 'cancelled', 'cancelled');
      else if (g.status === 'requires_action') finish(c, r, 'failed', 'Google asked for an action the connector never offers (a tool call); the round was ended');
      else finish(c, r, 'failed', `refused or failed at Google: ${(g.errors || []).map((x) => `${x.code}${x.message ? `: ${x.message}` : ''}`).join('; ') || 'no reason given'}`);
      try { const dir = c.archive || await caseFolder(c, await settingsFor(), HOME, DATA); c.archive = dir; await archiveReply(dir, r, g.raw, text); } catch (e) { log('ERROR', id, `archive of the reply: ${e.message}`); }
      log(r.state === 'done' ? 'DONE' : 'FAILED', id, `round ${n} (${r.type}) for ${c.client}, role ${c.role}, ${stateLevel(roundMode(c, r), r.level)}, ${r.model || c.model} at ${r.level}, "${c.label}": ${r.state}${r.finish ? ` (${r.finish})` : ''}${r.error ? `: ${r.error}` : ''}; tokens in ${r.tokens.input} (cached ${r.tokens.cached}), out ${r.tokens.output}, thinking ${r.tokens.thought}; cost ${amount(r.usd)} USD (${estimateOf(c, r) ? `estimated ${estimateShort(estimateOf(c, r))}` : 'not estimated'}${above(c, r) ? '; ABOVE the upper figure' : ''}); ${r.secs ?? '?'} s`);
      await forget(c, r);
    });
  }
  function finish(c, r, state, error = '', finish = '') { r.state = state; if (error) r.error = error; if (finish) r.finish = finish; r.finished_at = new Date().toISOString(); }
  async function forget(c, r) {
    r.delete_tried_ms = Date.now();
    try { await ask('delete', { interaction: r.interaction_id, model: r.model, case_id: c.id, round: r.n }); r.deleted = new Date().toISOString(); log('DELETED', c.id, `round ${r.n}: deleted at Google (${r.interaction_id})`); } catch (e) {
      if (e.status === 404) { r.deleted = new Date().toISOString(); return; }
      log('NOTE', c.id, `round ${r.n}: not yet deleted at Google (${e.message}); tried again later`);
    }
  }

  async function collect(id, waitSeconds) {
    if (!validId(id)) throw new UserError('That is not a case ID of this connector. advisor_list_cases shows the recent ones.');
    if (!readCase(id)) throw new UserError(`No case ${id} on this Mac. advisor_list_cases shows the recent ones.`);
    const end = Date.now() + Math.max(0, Math.min(45, waitSeconds)) * 1000;
    for (;;) {
      let c = readCase(id);
      const r = c.rounds[c.rounds.length - 1];
      if (r.state === 'queued' || r.state === 'preparing') kick();
      if (r.state === 'running') { await poll(id, r.n).catch((e) => log('NOTE', id, e.message)); c = readCase(id); }
      const last = c.rounds[c.rounds.length - 1];
      if (FINAL.has(last.state) || Date.now() + 3000 > end) return report(c);
      await new Promise((ok) => setTimeout(ok, Math.min(3000, end - Date.now())));
    }
  }

  // ---- Cancelling ---------------------------------------------------------------------------------------------------------------
  async function cancel(id) {
    if (!validId(id)) throw new UserError('That is not a case ID of this connector.');
    const r0 = await change(id, 'cancel', async (c) => {
      const r = c.rounds[c.rounds.length - 1];
      if (FINAL.has(r.state)) return { already: r.state };
      if (r.state === 'queued' || r.state === 'preparing') { finish(c, r, 'cancelled', '', 'cancelled before it was sent'); return { local: true }; }
      if (r.state === 'sending') throw new UserError('The round is being sent to Google at this moment. Cancel it again in a few seconds.');
      r.cancel_asked = 'user';
      await ask('cancel', { interaction: r.interaction_id });
      return { n: r.n };
    });
    if (r0.already) return `Case ${id}: its last round had already ended (${r0.already}). Nothing was cancelled.`;
    log('CANCEL', id, r0.local ? 'cancelled before it was sent' : `round ${r0.n}: Google was told to stop`);
    if (r0.local) return `Case ${id} cancelled before it was sent to Google. Nothing was charged.`;
    for (let i = 0; i < 4; i++) { await poll(id, r0.n).catch(() => {}); if (FINAL.has(readCase(id).rounds[r0.n - 1].state)) break; await new Promise((ok) => setTimeout(ok, 1500)); }
    const r = readCase(id).rounds[r0.n - 1];
    return FINAL.has(r.state) ? `Case ${id}: round ${r.n} ${r.state === 'cancelled' ? 'cancelled at Google' : `ended ${r.state}`}. Cost counted for what Google did before it stopped: ${amount(r.usd || 0)} USD.` : `Case ${id}: Google was told to stop round ${r.n}; it may take a moment. advisor_collect shows when it has.`;
  }

  // ---- What Claude is told ------------------------------------------------------------------------------------------------------
  function roundLine(c, r) {
    const head = `Round ${r.n} (${r.type === 'first' ? 'first, blind' : r.type}; ${stateLevel(roundMode(c, r), r.level)}): ${r.state.toUpperCase()}`;
    if (r.state === 'preparing') return `${head}: the documents are still being read; nothing has been sent yet.`;
    if (r.state === 'queued') return `${head}: waiting its turn (at most two cases run at once); nothing has been sent yet.`;
    if (r.state === 'sending') return `${head}: being sent to Google now.`;
    if (r.state === 'running') return `${head}: Google is working on it, for ${secs(Date.now() - r.sent_ms)} so far (${usualTime(c.role, roundMode(c, r), r.type === 'challenge').text}; ${settingsKnown() ? `the limit is ${limitMinutes(settingsKnown(), roundMode(c, r))} minutes` : 'the time limit of the settings is not known just now, so the round is not stopped for time (advisor_status says why)'}).${r.last_problem ? ` (Last look at Google failed: ${r.last_problem}; it is tried again.)` : ''} Call advisor_collect again.`;
    const t = r.tokens ? `Tokens: input ${int(r.tokens.input)}${r.tokens.cached ? ` (of which ${int(r.tokens.cached)} cached, billed lower)` : ''}, reply ${int(r.tokens.output)}, thinking ${int(r.tokens.thought)}.` : '';
    const cost = r.tokens ? `Cost: ${amount(r.usd || 0)} USD${r.cap_cost ? ` (${r.cap_cost})` : ''}${estimateOf(c, r) ? `; estimated beforehand ${estimateShort(estimateOf(c, r), ' USD')}` : ''}.${aboveWords(c, r)}` : r.doubt ? 'It may have been charged at Google: Google\'s figures never came, so it is not counted here.' : 'Nothing was charged.';
    return [`${head}${r.finish && r.state === 'done' && r.finish !== 'completed' ? `: ${r.finish}` : ''}${r.error ? `: ${r.error}` : ''}.`, r.secs != null ? `Time taken: ${secs(r.secs * 1000)}.` : '', t, cost, r.google_status ? `Google's finish state: ${r.google_status}.` : ''].filter(Boolean).join(' ');
  }
  function report(c) {
    const lastR = c.rounds[c.rounds.length - 1];
    const out = [`Case ${c.id} ("${shown(c.label)}"), ${c.kind === 'direct' ? 'direct question' : `role ${c.role}`}, ${c.model}. Level of the last round: ${stateLevel(roundMode(c, lastR), lastR.level)}.`];
    if (c.estimate) out.push(`Estimate before sending: about ${int(c.estimate.input)} input tokens${c.counted ? ` (Google counted ${int(c.counted)})` : ''}, about ${amount(c.estimate.usd)} USD${c.estimate.usd_max != null ? ` usually, up to about ${amount(c.estimate.usd_max)} USD` : ''}${c.estimate.basis ? ` (${c.estimate.basis})` : ''}.`);
    for (const r of c.rounds) out.push(roundLine(c, r));
    const last = c.rounds[c.rounds.length - 1];
    if (last.state === 'done') {
      const raw = rawReply(c.id, last.n);
      const text = replyText(raw);
      const rd = readable(text, last.type === 'challenge');
      out.push('', rd.structured ? '' : 'NOTE: the reply did not come in the structure asked for; it is given as it came.', marked(rd.text || '(Google gave no text.)', { direct: c.kind === 'direct' }));
      if (c.kind !== 'direct') out.push('', last.type === 'challenge' && !settingsKnown() ? 'Further challenge rounds left: not known just now (advisor_status says why).' : last.type === 'challenge' ? `Further challenge rounds left: ${Math.max(0, (settingsKnown() || {}).challenge_rounds - (c.rounds.length - 1))}.` : 'A challenge round (advisor_continue_case) can follow if you disagree.');
    } else if (last.no_answer) {
      const rd = readable(replyText(rawReply(c.id, last.n)), last.type === 'challenge');
      const again = 'it is charged again';
      out.push('', c.kind === 'direct' ? `NO ANSWER: Gemini gave no answer to the user's question. Tell the user so: there is no reply of Gemini to show. The connector does not send the question again by itself; ask again with advisor_ask_direct if the user wants (${again}).`
        : last.n === 1 ? `NO ANSWER: Gemini gave no answer in this round. The connector does not send it again by itself. If the answer is needed, open a new case with advisor_start_case (${again}). Never use a challenge round (advisor_continue_case) to get a first answer: it shows Gemini your position, and the first round is no longer blind.`
          : `NO ANSWER: Gemini gave no answer to the challenge. The connector does not send it again by itself, and no further challenge round can be added to this case. The earlier reply of this case stands as it was: it is the last round that ended done. Settle the open points against the sources, or open a new case with advisor_start_case (it starts blind; ${again}).`,
        `The rule is a count and nothing more (fewer than ${MIN_ANSWER} letters and digits in the answer text). What came is shown below as it came, so that nothing is hidden:`,
        marked(rd.text || '(Google gave no text.)'));
    } else if (FINAL.has(last.state) && last.n > 1) {
      out.push('', 'The earlier reply of this case is still available: it is the last round that ended done.');
    }
    if (c.archive) out.push(`Archive: ${c.archive}`);
    return out.filter((x, i) => x !== '' || i > 0).join('\n');
  }
  function list(n) {
    let ids = []; try { ids = fs.readdirSync(ROOT).filter(validId).sort().reverse().slice(0, n); } catch { /* none */ }
    const rows = ids.map(readCase).filter(Boolean).map((c) => {
      const last = c.rounds[c.rounds.length - 1];
      const usd = c.rounds.reduce((t, r) => t + (r.usd || 0), 0);
      const took = c.rounds.reduce((t, r) => t + (r.secs || 0), 0);
      return `${c.id}  "${shown(c.label)}"  ${last.state}${last.no_answer ? ', no answer' : ''}${c.rounds.length > 1 ? ` (round ${last.n})` : ''}  ${c.kind === 'direct' ? 'direct' : c.role}/${stateLevel(roundMode(c, last), last.level)}  ${amount(usd)} USD  ${took ? secs(took * 1000) : '-'}  ${c.client}  ${c.created.slice(0, 16).replace('T', ' ')}`;
    });
    return rows.length ? `Recent cases on this Mac, newest first (ID, label, state, role/level of the last round, cost, time, client, opened):\n${rows.join('\n')}` : 'No cases on this Mac yet.';
  }
  // ---- What this Mac has measured ---------------------------------------------------------------------------------------------
  // The finished rounds of a role, a switch and a kind (first rounds and direct questions, or challenge rounds), newest
  // first. Only rounds that ended done count: one that failed, or held no answer, is left out. Of each: the reply with its
  // thinking, what Google billed as input beyond what was sent (`again`, lib/modes.js), and the time.
  const recent = () => { try { return fs.readdirSync(ROOT).filter(validId).sort().reverse().slice(0, 300).map(readCase).filter(Boolean); } catch { return []; } };
  function measuredRounds(role, mode, challenge = false) {
    const out = [];
    for (const c of recent()) {
      if (c.role !== role) continue;
      for (const r of challenge ? c.rounds.filter((x) => x.type === 'challenge').reverse() : c.rounds.slice(0, 1)) {
        if (!r || r.state !== 'done' || !r.tokens || roundMode(c, r) !== mode) continue;
        const reply = written(r); const sent = sentIn(c, r.n) + ROUND_EXTRA;
        // Rounds of rc.4 and before name no mode; their time was recorded wrongly, often as 0 s, and does not count.
        out.push({ reply, again: Math.max(0, ((r.tokens.input || 0) - sent) / (sent + reply)), secs: r.mode && Number.isFinite(r.secs) ? r.secs : null });
      }
    }
    return out;
  }
  const written = (r) => (r.tokens ? (r.tokens.output || 0) + (r.tokens.thought || 0) : 0);
  // The input of a round as it is sent. Of the case itself the higher of two counts: Google's, and the connector's own of
  // the text and the pictures of the pages, because Google's can leave those pictures out and bills them all the same.
  // For a challenge round every earlier reply with its thinking, by Google's own figures for them, and every challenge up
  // to and with its own (not the signature Google packs a thought in, which is long and is not billed as text).
  function sentIn(c, n) {
    let t = caseSize(c);
    for (const x of c.rounds) { if (x.n < n) t += written(x); if (x.n <= n && x.challenge) t += textTokens(x.challenge); }
    return t;
  }
  function caseSize(c) {
    const e = c.estimate || {};
    if (e.size) return Math.max(c.counted || 0, e.size.input);
    // A case of rc.10 or before kept no count of its pictures apart: they are added where the bill of its first round
    // shows that Google's count had left them out.
    const counted = c.counted || e.input || 0; const first = (c.rounds[0] || {}).tokens;
    const pictures = (c.documents || []).reduce((s, d) => s + (d.pages || d.slides || 0), 0) * PAGE_TOKENS;
    return pictures && first && first.input >= 0.97 * (counted + pictures) ? counted + pictures : counted;
  }
  // The input tokens of pictures (and of files as such) in a bill, and the size of the picture of one page as this Mac
  // has seen it billed: the median of the last ten rounds with files whose pages are known, in one pass (in more, the text
  // is billed more than once as well). Until there is one, the first value.
  function picturesIn(raw) { const l = raw && raw.usage && raw.usage.input_tokens_by_modality; return Array.isArray(l) ? l.reduce((t, x) => t + (x && ['image', 'document'].includes(String(x.modality).toLowerCase()) ? Number(x.tokens) || 0 : 0), 0) : undefined; }
  function pageTokens() {
    const out = [];
    for (const c of recent()) {
      const s = c.estimate && c.estimate.size; const r = c.rounds[0];
      if (!s || !s.pages || !s.known || !r || r.state !== 'done' || !r.tokens || !r.tokens.pictures) continue;
      if (r.tokens.input - r.tokens.pictures > 1.5 * (s.text + ROUND_EXTRA)) continue;
      const one = (r.tokens.pictures - s.photos * PHOTO_TOKENS) / s.pages;
      if (one >= 100 && one <= 3000) out.push(one);
      if (out.length >= LEARN_FROM) break;
    }
    return out.length ? median(out) : PAGE_TOKENS;
  }
  const median = (a) => { const b = [...a].sort((x, y) => x - y); const m = Math.floor(b.length / 2); return b.length % 2 ? b[m] : (b[m - 1] + b[m]) / 2; };
  // What to expect of a round, usually and at most: the first values until LEARN_AFTER such rounds are measured, then the
  // median of the last LEARN_FROM. The most is the most seen so far: in every such round on this Mac, and in the first
  // values; it never sinks back, so that a costly round is not forgotten after ten cheap ones.
  function toExpect(role, mode, challenge = false) {
    const m = measuredRounds(role, mode, challenge); const first = firstValues(role, mode, challenge);
    const last = m.slice(0, LEARN_FROM); const enough = last.length >= LEARN_AFTER;
    const usual = enough ? { reply: Math.round(median(last.map((x) => x.reply))), again: median(last.map((x) => x.again)) } : first.usual;
    return { usual, most: { reply: Math.max(first.most.reply, usual.reply, ...m.map((x) => x.reply)), again: Math.max(first.most.again, usual.again, ...m.map((x) => x.again)) },
      basis: enough ? `the median of the last ${last.length} such rounds on this Mac, and the most seen so far` : `first values, until this Mac has measured ${LEARN_AFTER} ${challenge ? 'challenge rounds' : 'rounds'} of the role ${role} in ${modeShort(mode)}` };
  }
  // The time to expect, in the same way: what is usual and the longest seen so far.
  function usualTime(role, mode, challenge = false) {
    const all = measuredRounds(role, mode, challenge).filter((x) => x.secs != null).map((x) => x.secs); const first = firstValues(role, mode, challenge);
    const last = all.slice(0, LEARN_FROM); const enough = last.length >= LEARN_AFTER;
    const usual = enough ? median(last) : first.usual.secs; const most = Math.max(first.most.secs, usual, ...all);
    return { most, text: `such a round usually takes about ${secs(usual * 1000)}, and the longest so far took about ${secs(most * 1000)} (${enough ? `the median of the last ${last.length} on this Mac, and the longest seen so far` : `first values, until this Mac has timed ${LEARN_AFTER} ${challenge ? 'challenge rounds' : 'rounds'} of the role ${role} in ${modeShort(mode)}`})` };
  }
  // The same before sending, with the limit, and a warning where the longest so far comes close to it.
  function timeWords(role, mode, challenge = false) {
    const u = usualTime(role, mode, challenge); const limit = limitMinutes(settingsKnown(), mode);
    const near = u.most >= 0.75 * limit * 60;
    return `${u.text}. The limit is ${plural(limit, 'minute')}${mode === 'power' ? ' (in Power, twice the case time limit of the settings)' : ''}: a round still running then is stopped, gives no answer, and is charged for what Google did until then.${near ? ` THE LONGEST SO FAR ${u.most > limit * 60 ? 'IS OVER' : 'IS CLOSE TO'} THE LIMIT: tell the user, who can raise it in the settings window.` : ''}`;
  }
  // The estimate of a round, usually and at most: the input as Google will bill it, the reply, and the cost of both.
  function costed(input, expect, price) {
    const st = settingsNow(); const sp = st && st.spend && st.spend.rate ? st.spend : null;
    const sent = input + ROUND_EXTRA;
    const at = (x) => { const billed = Math.round(sent + x.again * (sent + x.reply)); return { billed, usd: (billed * price.input + x.reply * price.output) / 1e6 }; };
    const cap = (v) => (sp ? `about ${amount(v * sp.rate)} ${sp.currency}` : '');
    const u = at(expect.usual); const m = at(expect.most);
    return { input, billed: u.billed, billed_max: m.billed, reply: expect.usual.reply, reply_max: expect.most.reply, usd: u.usd, usd_max: m.usd, cap: cap(u.usd), cap_max: cap(m.usd), basis: expect.basis };
  }
  // In words: always two figures, and what the upper one is.
  function estimateWords(e) {
    const cap = (t) => (t ? ` (${t})` : '');
    return `Estimated cost: about ${amount(e.usd)} USD usually${cap(e.cap)}, up to about ${amount(e.usd_max)} USD${cap(e.cap_max)}: about ${int(e.billed)} input tokens as Google bills them and a reply of about ${int(e.reply)} tokens with its thinking usually, up to about ${int(e.billed_max)} and ${int(e.reply_max)} (${e.basis}). The upper figure is worked out from the most seen so far and is not a limit: a round can cost more, and the monthly cap counts the real cost.`;
  }
  const estimateShort = (e, unit = '') => (e.usd_max == null ? `${amount(e.usd)}${unit}` : `${amount(e.usd)}${unit} usually, up to ${amount(e.usd_max)}${unit}`);
  // A round that cost more than the upper figure it was given: said in plain words with its result.
  const above = (c, r) => { const e = estimateOf(c, r); return Boolean(e && e.usd_max != null && r.usd > e.usd_max + 1e-9); };
  function aboveWords(c, r) {
    if (!above(c, r)) return '';
    const e = estimateOf(c, r); let a = amount(r.usd); let b = amount(e.usd_max);
    if (a === b) { a = r.usd.toFixed(5); b = e.usd_max.toFixed(5); }
    return ` THIS ROUND COST MORE THAN THE UPPER FIGURE IT WAS GIVEN: ${a} USD, against up to ${b} USD. That figure was the most seen until then, not a limit. The monthly cap has counted the real cost${r.state === 'done' ? ', and the next estimates take this round into account' : ''}. Tell the user.`;
  }
  // The estimate a round was given: the case's for the first round, its own for a challenge round (none before rc.7).
  const estimateOf = (c, r) => (r.n === 1 ? c.estimate : r.estimate) || null;

  // For the status: the rounds running now, and the last that ended.
  function overview() {
    const act = activeIds().map(readCase).filter(Boolean);
    const running = act.flatMap((c) => c.rounds.filter((r) => ['running', 'sending'].includes(r.state)).map((r) => `${c.id} "${shown(c.label)}" round ${r.n}`));
    const waiting = act.flatMap((c) => c.rounds.filter((r) => ['queued', 'preparing'].includes(r.state)).map((r) => `${c.id} round ${r.n}`));
    const stored = act.flatMap((c) => c.rounds.filter((r) => FINAL.has(r.state) && r.interaction_id && !r.deleted).map((r) => `${c.id} round ${r.n}`));
    return { running, waiting, stored };
  }
  return { open, challenge, collect, cancel, list, overview, tick, readCase };
}
// The mode of a round. Rounds of rc.4 and before have none: their case's depth says it (full was Power).
const roundMode = (c, r) => (r && r.mode) || (c.mode && c.mode !== 'auto' ? c.mode : c.depth === 'full' ? 'power' : 'on');
// Time taken by a round: from the moment this Mac sent it to Google's last change of it, so that a round that ended while
// the Mac slept is not counted as running on. Google's own "created" can lie near the end of the round, so it is not used.
// Without Google's time, or with one before the sending or after now, the time measured on this Mac.
export function timeTaken(sentMs, updated, nowMs) {
  if (!sentMs) return null;
  const g1 = Date.parse(updated || '');
  const end = Number.isFinite(g1) && g1 >= sentMs && g1 <= nowMs + 5_000 ? Math.min(g1, nowMs) : nowMs;
  return Math.max(0, Math.round((end - sentMs) / 1000));
}
const sizeText = (b) => (b >= 1048576 ? `${(b / 1048576).toFixed(1)} MB` : `${Math.max(1, Math.round(b / 1024))} KB`);
