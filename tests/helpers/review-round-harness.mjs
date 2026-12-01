// review-round-harness.mjs — run a workflow script under node with stubbed
// agents, so its branching is tested without a model (#3444).
//
// Usage: node review-round-harness.mjs <script.js> <scenario.json>
//
// The scenario is {args, stubs, exec}:
//   args   the workflow's `args`, verbatim;
//   stubs  {label: [response, ...]}: each agent() call with that label takes
//          the next response in order. A subagent's response is its returned
//          text, an object, or null (it returned nothing). A command agent's
//          response is {exit_code, stdout}, stdout given as a string or as
//          the JSON value it prints;
//   exec   labels whose command agent really runs its command with zsh, in
//          place of a stub, so a test can drive round-op.zsh for real.
// An agent() call with no response left fails the run, so a test also proves
// what was NOT called. A command agent's call records its command as `cmd`:
// the prompt's text after its first blank line; a subagent's call records its
// whole prompt as `prompt`.
//
// Prints one JSON object: {result, calls: [{label, agentType, phase, cmd,
// prompt}], logs, error}. Like the Workflow runtime, Date.now(), argless new Date() and
// Math.random() throw, and the script has no filesystem or process access.

import { readFileSync } from 'node:fs'
import { spawnSync } from 'node:child_process'

const [scriptPath, scenarioPath] = process.argv.slice(2)
const source = readFileSync(scriptPath, 'utf8').replace(/^export const meta\b/m, 'const meta')
const scenario = JSON.parse(readFileSync(scenarioPath, 'utf8'))
const stubs = scenario.stubs || {}
const exec = new Set(scenario.exec || [])
const calls = []
const logs = []
let currentPhase = null

async function agent(prompt, opts = {}) {
  const label = opts.label || '(none)'
  const cmd = opts.schema ? prompt.slice(prompt.indexOf('\n\n') + 2) : null
  calls.push({ label, agentType: opts.agentType || null, phase: opts.phase || currentPhase, cmd,
    prompt: opts.schema ? null : prompt })
  if (exec.has(label)) {
    const r = spawnSync('zsh', ['-c', cmd], { encoding: 'utf8' })
    return { exit_code: r.status === null ? 137 : r.status, stdout: r.stdout }
  }
  const queue = stubs[label]
  if (!queue || queue.length === 0) throw new Error(`unexpected agent call: ${label}`)
  const r = queue.shift()
  if (r && typeof r === 'object' && 'stdout' in r && typeof r.stdout !== 'string') {
    return Object.assign({}, r, { stdout: JSON.stringify(r.stdout) })
  }
  return r
}

const parallel = async thunks => Promise.all(thunks.map(t => t().catch(() => null)))
const pipeline = async (items, ...stages) => Promise.all(items.map(async (item, i) => {
  let v = item
  for (const s of stages) v = await s(v, item, i)
  return v
}))
const log = m => logs.push(String(m))
const phase = t => { currentPhase = t }
const budget = { total: null, spent: () => 0, remaining: () => Infinity }
const workflow = async () => { throw new Error('nested workflow() is not stubbed') }

const RealDate = Date
globalThis.Date = class extends RealDate {
  constructor(...a) {
    if (a.length === 0) throw new Error('new Date() is unavailable in a workflow script')
    super(...a)
  }
  static now() { throw new Error('Date.now() is unavailable in a workflow script') }
}
Math.random = () => { throw new Error('Math.random() is unavailable in a workflow script') }

const AsyncFunction = Object.getPrototypeOf(async function () {}).constructor
let result = null, error = null
try {
  const run = new AsyncFunction('agent', 'parallel', 'pipeline', 'log', 'phase', 'args', 'budget',
    'workflow', 'process', 'require', source)
  result = await run(agent, parallel, pipeline, log, phase, scenario.args, budget, workflow,
    undefined, undefined)
} catch (e) {
  error = String(e && e.message ? e.message : e)
}
process.stdout.write(JSON.stringify({ result, calls, logs, error }) + '\n')
