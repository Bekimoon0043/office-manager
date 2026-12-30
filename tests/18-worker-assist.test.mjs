// The language model step of the worker, with a stand-in for the model and for the database. No call leaves this computer.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import Anthropic from '@anthropic-ai/sdk';
import { answerOf, assist, faultOf, readingSchema, request } from '../worker/assist.mjs';

const FIELDS = [{ key: 'invoice_no', label: 'Invoice number', kind: 'text', line: false }, { key: 'description', label: 'Item', kind: 'text', line: true }];
const JOB = { job_id: 'j1', ref: 'LC-DR-1', lease: 'l1', purpose: 'read', model: 'claude-opus-5-6', instructions: 'Read the invoice.', kind: 'Invoice', fields: FIELDS, files: [{ bucket: 'b', path: 'p', mime_type: 'application/pdf', size: 10 }] };
const CELL = { key: 'invoice_no', row: 0, original: 'A-1', value: 'A-1', unit: null, page: 1, doubt: null };
const reply = (body, stop = 'end_turn') => ({ stop_reason: stop, usage: { input_tokens: 5, output_tokens: 7 }, content: [{ type: 'thinking', thinking: '' }, { type: 'text', text: typeof body === 'string' ? body : JSON.stringify(body) }] });

function stand(jobs, answer, { download = async () => ({ data: new Blob(['%PDF-1']) }) } = {}) {
  const calls = [], sent = [], log = [];
  const supabase = {
    storage: { from: () => ({ download }) },
    rpc: async (fn, a) => { calls.push([fn, a]); return fn === 'worker_claim_ai' ? { data: jobs.length ? [jobs.shift()] : [] } : { data: { state: 'review' } }; },
  };
  const client = { messages: { stream: (r) => { sent.push(r); return { finalMessage: async () => { if (answer instanceof Error) throw answer; return answer; } }; } } };
  return { calls, sent, log, run: () => assist(supabase, (...x) => log.push(JSON.stringify(x)), client) };
}
const last = (s) => s.calls.filter(([f]) => f !== 'worker_claim_ai').at(-1);

test('A paper goes to the approved model once, and the prepared details come back with the lease', async () => {
  const s = stand([JOB], reply({ fields: [CELL] }));
  assert.equal(await s.run(), 1);
  const [r] = s.sent;
  assert.equal(r.model, 'claude-opus-5-6');
  assert.deepEqual(r.messages[0].content.map((c) => c.type), ['document', 'text']);
  assert.equal(r.output_config.format.type, 'json_schema');
  for (const no of ['temperature', 'tools', 'tool_choice', 'thinking']) assert.equal(r[no], undefined, no);
  assert.deepEqual(last(s), ['worker_ai_result', { p_job: 'j1', p_lease: 'l1', p_result: { fields: [CELL] }, p_usage: { input: 5, output: 7 } }]);
  assert.ok(!s.log.join().includes('A-1'), 'no content of the paper in the log');
});

test('A refusal, a cut result, a broken result and a broken schema never become details', async () => {
  for (const [message, kind, permanent] of [[reply('', 'refusal'), 'refused', true], [reply('{"fields":[', 'max_tokens'), 'too_long', true], [reply('no json'), 'format', false], [reply({ fields: [] }, 'schema_enforcement_failed'), 'format', false]]) {
    const s = stand([JOB], message); await s.run();
    assert.equal(last(s)[0], 'worker_ai_fail'); assert.equal(last(s)[1].p_kind, kind); assert.equal(last(s)[1].p_permanent, permanent);
  }
});

test('Each kind of failure gets its own name, and only some are tried again', () => {
  const api = (status, message = 'x') => Anthropic.APIError.generate(status, { error: { message } }, message, new Headers());
  const seen = (e) => { const f = faultOf(e); return [f.kind, f.permanent]; };
  assert.deepEqual(seen(api(401)), ['sign_in', true]);
  assert.deepEqual(seen(api(400, 'Your credit balance is too low')), ['billing', true]);
  assert.deepEqual(seen(api(404)), ['configuration', true]);
  assert.deepEqual(seen(api(413)), ['too_long', true]);
  assert.deepEqual(seen(api(429)), ['busy', false]);
  assert.deepEqual(seen(api(529)), ['unavailable', false]);
  assert.deepEqual(seen(new Anthropic.APIConnectionError({ message: 'x' })), ['unavailable', false]);
  assert.deepEqual(seen(new Anthropic.APIConnectionTimeoutError()), ['timeout', false]);
  assert.deepEqual(seen(new Error('Could not resolve authentication method.')), ['sign_in', true]);
});

test('A file the model cannot read, or one that is too large, goes to a person without a call', async () => {
  for (const [file, kind] of [[{ mime_type: 'application/msword', size: 10 }, 'file'], [{ mime_type: 'application/pdf', size: 40e6 }, 'too_long']]) {
    const s = stand([{ ...JOB, files: [{ bucket: 'b', path: 'p', ...file }] }], reply({ fields: [] })); await s.run();
    assert.equal(s.sent.length, 0); assert.equal(last(s)[1].p_kind, kind);
  }
});

test('One failed paper does not stop the next one', async () => {
  let n = 0;
  const s = stand([JOB, { ...JOB, job_id: 'j2' }], reply({ fields: [CELL] }), { download: async () => (n++ ? { data: new Blob(['x']) } : { error: { message: 'x' } }) });
  assert.equal(await s.run(), 2);
  assert.deepEqual(s.calls.filter(([f]) => f !== 'worker_claim_ai').map(([f]) => f), ['worker_ai_fail', 'worker_ai_result']);
});

test('The request for an explanation carries the report as data and asks for both languages', async () => {
  const r = await request(null, { ...JOB, purpose: 'explain', files: null, report: { progress: 41 } });
  assert.match(r.messages[0].content, /<report>\n\{"progress":41\}\n<\/report>/);
  assert.deepEqual(r.output_config.format.schema.required, ['en', 'am']);
  assert.deepEqual(answerOf(reply({ en: 'a', am: 'b' })), { en: 'a', am: 'b' });
  assert.deepEqual(readingSchema(FIELDS).properties.fields.items.properties.key.enum, ['invoice_no', 'description']);
});
