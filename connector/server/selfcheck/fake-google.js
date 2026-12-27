// A stand-in of Google's Gemini API for the self-check: on this Mac only (127.0.0.1), with a made-up key, answering the
// requests the connector makes in the shapes Google documents (Interactions API, background mode; the token counter;
// a model's description). Nothing here reaches Google. What the stand-in should do with a round is chosen by made-up
// marks in the question, such as [[slow:4000]], [[fail]], [[incomplete]], [[400]], [[429]], [[drop]], [[blocked]]; and
// replies that hold no answer: [[wait]] (the structure with "WAIT" and "..." in it, as Google once gave), [[empty]],
// [[few]], and [[nopoints]] in a challenge; [[short]] is a short but real answer. [[numbered]] in a challenge: points
// that begin with their own number.
import http from 'node:http';
import crypto from 'node:crypto';

// A made-up key in the form Google AI Studio issues since May 2026: "AQ." and letters, digits, - and _.
export const TEST_KEY = `AQ.${crypto.randomBytes(60).toString('base64url')}`;

export async function startFakeGoogle() {
  const state = {
    key: TEST_KEY, workMs: 800, seen: [], calls: [], bodies: [], interactions: new Map(), deleted: new Set(), down: false,
    bill: null, // made-up figures for the round that ends next: { input, pictures, output, thought }
    once: {}, // one-off behaviours: { create: 429 | 500 | 'drop', retryAfter }
  };
  // A file counts by a fixed made-up size, not by the length of its bytes as they travel.
  const tokens = (s) => Math.ceil(Buffer.byteLength(String(s).replace(/"data":"[^"]*"/g, `"data":"${'x'.repeat(2000)}"`)) / 4);
  const textOf = (input) => JSON.stringify(input);
  const marks = (t) => ({
    slow: Number((/\[\[slow:(\d+)\]\]/.exec(t) || [])[1] || 0),
    fail: t.includes('[[fail]]'), incomplete: t.includes('[[incomplete]]'), blocked: t.includes('[[blocked]]'),
    e400: t.includes('[[400]]'), e429: t.includes('[[429]]'), drop: t.includes('[[drop]]'), prose: t.includes('[[prose]]'),
    // Google's two times: both the same second near the end (as seen live), "updated" missing, "updated" before the sending.
    gsame: t.includes('[[gsame]]'), gnoupdated: t.includes('[[gnoupdated]]'), gearly: t.includes('[[gearly]]'),
  });
  // A reply in the structure asked for, made up from what was asked.
  function reply(body) {
    const schema = body.response_format && body.response_format.schema;
    const challenge = schema && schema.properties && schema.properties.points;
    const lastUser = [...body.input].reverse().find((s) => s.type === 'user_input');
    const q = (lastUser.content.find((c) => c.type === 'text' && /^(Question|Challenge)/.test(c.text)) || lastUser.content[lastUser.content.length - 1]).text || '';
    const all = textOf(body.input);
    if (all.includes('[[prose]]')) return 'A made-up reply in plain prose, not in the structure asked for.';
    if (all.includes('[[empty]]')) return '';
    if (all.includes('[[few]]')) return 'OK.';
    if (all.includes('[[numbered]]') && challenge) return JSON.stringify({ points: ['1. The made-up first point', '2) The made-up second point', 'The made-up third point', '4. Clause 4 of the made-up contract stands'].map((point, i) => ({ point, position: i % 2 ? 'I concede' : 'I maintain', reason: 'The made-up source supports it.', evidence_that_would_change_my_answer: 'A made-up later ruling.' })), conclusion: 'Made-up conclusion after a challenge with numbered points.', sources: [] });
    if (all.includes('[[nopoints]]') && challenge) return '{"points": [], "conclusion": "WAIT", "sources": []}';
    if (all.includes('[[wait]]')) return '{"conclusion": "WAIT", "reasoning": "...", "assumptions": [], "uncertainties": [], "sources": []}';
    if (all.includes('[[short]]')) return JSON.stringify({ conclusion: 'No.', reasoning: 'The made-up clause was never signed.', assumptions: [], uncertainties: [], sources: [] });
    if (challenge) return JSON.stringify({ points: [{ point: 'The made-up first point', position: 'I maintain', reason: 'The made-up source supports it.', evidence_that_would_change_my_answer: 'A made-up later ruling.' }, { point: 'The made-up second point', position: 'I concede', reason: 'The other position is better supported.', evidence_that_would_change_my_answer: 'None.' }], conclusion: `Made-up conclusion after the challenge on: ${q.slice(0, 80)}`, sources: ['Made-up Act 2020, s. 1'] });
    return JSON.stringify({ conclusion: `Made-up conclusion on: ${q.slice(0, 120)}`, reasoning: 'Made-up reasoning, in two steps.', assumptions: ['A made-up assumption'], uncertainties: ["I don't know the made-up date."], sources: ['Made-up Rules 2019, r. 3'] });
  }
  const send = (res, status, obj, headers = {}) => { const b = JSON.stringify(obj); res.writeHead(status, { 'Content-Type': 'application/json', 'Content-Length': Buffer.byteLength(b), ...headers }); res.end(b); };
  const err = (res, status, code, message, headers) => send(res, status, { error: { code, message } }, headers);

  const server = http.createServer((req, res) => {
    const chunks = [];
    req.on('data', (c) => chunks.push(c));
    req.on('end', () => {
      const raw = Buffer.concat(chunks).toString('utf8');
      const key = req.headers['x-goog-api-key'];
      const call = { method: req.method, path: req.url, key: key === state.key ? 'test key' : key ? 'other key' : 'none', bytes: raw.length, at: Date.now(), headers: Object.keys(req.headers) };
      state.calls.push(call);
      if (key !== state.key) { err(res, 401, 'authentication_failed', 'API key not valid. Please pass a valid API key.'); return; }
      let m;
      if (req.method === 'GET' && req.url === '/v1beta/models?pageSize=1') { send(res, 200, { models: [{ name: 'models/made-up' }] }); return; }
      if (req.method === 'GET' && (m = /^\/v1beta\/models\/([a-z0-9.-]+)$/.exec(req.url))) { send(res, 200, { name: `models/${m[1]}`, displayName: m[1] }); return; }
      if (req.method === 'POST' && (m = /^\/v1beta\/models\/([a-z0-9.-]+):countTokens$/.exec(req.url))) {
        let b; try { b = JSON.parse(raw); } catch { err(res, 400, 'invalid_request', 'not JSON'); return; }
        if (state.once.count) { const s = state.once.count; delete state.once.count; err(res, s, 'internal', 'made-up counter failure'); return; }
        const n = tokens(JSON.stringify(b.generateContentRequest.contents)) + tokens(JSON.stringify(b.generateContentRequest.systemInstruction));
        send(res, 200, { totalTokens: state.countOverride || n }); return;
      }
      if (req.method === 'POST' && req.url === '/v1beta/interactions') {
        let b; try { b = JSON.parse(raw); } catch { err(res, 400, 'invalid_request', 'not JSON'); return; }
        state.bodies.push(b);
        const t = textOf(b.input); const mk = marks(t);
        const once = state.once.create; if (once) delete state.once.create;
        if (mk.drop || once === 'drop') { req.socket.destroy(); return; }
        if (once === 429 || mk.e429) { err(res, 429, 'rate_limit_exceeded', 'Made-up: too many requests.', state.once.retryAfter ? { 'Retry-After': String(state.once.retryAfter) } : {}); return; }
        if (once === 500) { err(res, 500, 'internal', 'Made-up internal error.'); return; }
        if (once === 403) { err(res, 403, 'FREE_TIER_VERIFICATION_REQUIRED', 'Made-up: this model needs the paid tier.'); return; }
        if (mk.e400) { err(res, 400, 'invalid_request', 'Made-up: thinking_level is not valid for this model.'); return; }
        const officePart = JSON.stringify(b.input).match(/"mime_type":"(application\/vnd\.(?:openxmlformats|oasis|ms-)[^"]*|application\/msword)"/);
        if (t.includes('[[nooffice]]') && officePart) { err(res, 400, 'invalid_request', `Made-up: Unsupported MIME type for this model: ${officePart[1]}.`); return; }
        if (t.includes('[[nocache]]')) { err(res, 400, 'invalid_request', 'Made-up: Unknown field cache_control.'); return; }
        if (b.cache_control !== undefined && JSON.stringify(b.cache_control) !== '{"mode":"off"}') { err(res, 400, 'invalid_request', 'Made-up: cache_control.mode must be "off".'); return; }
        const allowed = ['model', 'input', 'system_instruction', 'generation_config', 'response_format', 'background', 'store', 'tools', 'cache_control', 'service_tier', 'safety_settings', 'previous_interaction_id'];
        const unknown = Object.keys(b).filter((k) => !allowed.includes(k));
        if (unknown.length) { err(res, 400, 'invalid_request', `Unknown field ${unknown[0]}`); return; }
        if (b.background && b.store === false) { err(res, 400, 'invalid_request', 'background requires store'); return; }
        const id = `int_${crypto.randomBytes(8).toString('hex')}`;
        // Input served from the cache: the longest earlier input that this one begins with.
        const flat = JSON.stringify(b.input); const sys = b.system_instruction || '';
        let cached = 0;
        for (const x of state.seen) if (flat.startsWith(x.slice(0, -1)) && x.length > 200) cached = Math.max(cached, tokens(x) + tokens(sys));
        state.seen.push(flat);
        const input = tokens(flat) + tokens(sys);
        const now = new Date().toISOString();
        const it = { id, status: 'in_progress', model: b.model, created: now, updated: now, flat, body: b, mk, done: Date.now() + (mk.slow || state.workMs), usage: { total_input_tokens: input, total_cached_tokens: Math.min(cached, input), total_output_tokens: 0, total_thought_tokens: 0, total_tool_use_tokens: 0, total_tokens: input } };
        state.interactions.set(id, it);
        send(res, 200, { id, status: 'in_progress', model: b.model, created: now, updated: now });
        return;
      }
      if ((m = /^\/v1beta\/interactions\/([A-Za-z0-9_.-]+)(\/cancel)?$/.exec(req.url))) {
        const it = state.interactions.get(m[1]);
        if (!it) { err(res, 404, 'not_found', 'Interaction not found.'); return; }
        if (req.method === 'DELETE' && !m[2] && state.once.delete) { const code = state.once.delete; delete state.once.delete; err(res, code, 'internal', 'Made-up: the deletion failed.'); return; }
        if (req.method === 'DELETE' && !m[2]) { state.interactions.delete(m[1]); state.deleted.add(m[1]); send(res, 200, {}); return; }
        if (req.method === 'POST' && m[2]) { if (it.status === 'in_progress') { it.status = 'cancelled'; it.updated = new Date().toISOString(); it.usage.total_output_tokens = 5; it.usage.total_thought_tokens = 100; } send(res, 200, { id: it.id, status: it.status }); return; }
        if (req.method === 'GET' && !m[2]) {
          if (it.status === 'in_progress' && Date.now() >= it.done) {
            it.updated = new Date().toISOString();
            if (it.mk.gsame) it.created = it.updated;
            if (it.mk.gearly) it.updated = new Date(Date.now() - 600_000).toISOString();
            if (it.mk.fail) { it.status = 'failed'; it.errors = [{ code: 'internal', message: 'Made-up failure while thinking.' }]; it.usage.total_thought_tokens = 300; }
            else if (it.mk.blocked) { it.status = 'failed'; it.errors = [{ code: 'content_blocked', message: 'Made-up: the request was blocked by a safety policy (dangerous chemistry).' }]; }
            else {
              it.status = it.mk.incomplete ? 'incomplete' : 'completed';
              const text = reply(it.body); const cut = it.mk.incomplete ? text.slice(0, 60) : text;
              it.steps = [...it.body.input, { type: 'thought', signature: `sig-${crypto.randomBytes(6).toString('hex')}`, summary: [{ type: 'text', text: 'Made-up thought summary.' }] }, { type: 'model_output', content: [{ type: 'text', text: cut }] }];
              it.usage.total_output_tokens = tokens(cut); it.usage.total_thought_tokens = 1200;
              if (state.bill) {
                const x = state.bill; state.bill = null;
                Object.assign(it.usage, { total_input_tokens: x.input, total_cached_tokens: 0, total_output_tokens: x.output, total_thought_tokens: x.thought, input_tokens_by_modality: [{ modality: 'text', tokens: x.input - (x.pictures || 0) }, ...(x.pictures ? [{ modality: 'image', tokens: x.pictures }] : [])] });
              }
            }
            it.usage.total_tokens = it.usage.total_input_tokens + it.usage.total_output_tokens + it.usage.total_thought_tokens;
          }
          const out = { id: it.id, status: it.status, model: it.model, created: it.created, updated: it.updated, usage: it.usage };
          if (it.mk.gnoupdated) delete out.updated;
          if (it.steps) out.steps = it.steps;
          if (it.errors) out.errors = it.errors;
          send(res, 200, out); return;
        }
      }
      err(res, 404, 'not_found', `No such path: ${req.method} ${req.url}`);
    });
  });
  server.keepAliveTimeout = 1000;
  await new Promise((r) => server.listen(0, '127.0.0.1', r));
  const port = server.address().port;
  const sockets = new Set(); server.on('connection', (s) => { sockets.add(s); s.on('close', () => sockets.delete(s)); });
  return {
    port, state,
    // Out of reach, as when this Mac is offline: the port refuses connections until `up()`.
    async down() { for (const s of sockets) s.destroy(); await new Promise((r) => server.close(r)); },
    async up() { await new Promise((r, j) => { server.once('error', j); server.listen(port, '127.0.0.1', r); }); },
    close: () => new Promise((r) => { for (const s of sockets) s.destroy(); server.close(() => r()); }),
  };
}
