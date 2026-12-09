export const meta = {
  name: 'resolve-issue-review-round',
  description: 'Run exactly one resolve-issue review round: panel, gate observation, decide, risk, loop, fix',
  whenToUse: 'Launched by the resolve-issue root at a round boundary, after it minted the tree and started the gate',
  phases: [
    { title: 'Panel', detail: 'the round-panel subagent plans, this script dispatches the reviewers, the round-panel subagent aggregates' },
    { title: 'Gate', detail: 'wait for the detached gate the root started, then judge it' },
    { title: 'Decide', detail: 'the round-decide subagent settles every decides: claim' },
    { title: 'Risk', detail: 'the round-risk subagent assesses the blockers, when on' },
    { title: 'Consolidate', detail: 'one resolve-story-loop.zsh invocation' },
    { title: 'Fix', detail: 'the round-fix subagent, when the loop status asks for one' },
  ],
}

// review-round.js — one review round of /development:resolve-issue as a
// workflow (#3444, epic #3441). A checked-in file: no skill or reference text
// asks a model to write or change it at run time. The root launches it by path
// with its own <skill-base-dir> (#3442), after it has minted T and started the
// detached gate (round protocol steps 1 and 2, which stay the root's), and
// with the panel handoff already written. This script then owns steps 3-5 as
// #3442 split them, plus the round's decide, risk and fix passes, in the order
// the round protocol fixes:
//
//   panel -> observe the gate -> decide -> risk -> loop -> fix
//
// The gate is waited on only after an ok panel verdict: a panel step that
// fails or returns any other verdict ends the round at once, the gate still
// running, so the root stops it with step 2's handle (core.md step 3).
//
// The panel step is three dispatches, because a subagent this script starts
// is given no Agent tool and so can dispatch nothing (#3536): a round-panel
// subagent PLANS the round and writes one panel-dispatch/v1 file listing every
// reviewer, its agentType and its prompt file; this script dispatches every
// listed reviewer at once with agent(); a round-panel subagent AGGREGATES
// their replies and writes the panel verdict. The aggregate may ask for one
// more dispatch pass, the carry re-dispatch or the fallback panel (#2909),
// and is then run again on every reply; a third pass is never dispatched. No
// round step dispatches a subagent from inside a subagent.
//
// It runs ONE round and returns. It never starts a second panel: the next
// boundary, a red or drifted gate (steps 6 and 7), every recovery arm, every
// escalation and every human question are the root's.
//
// A workflow script reads no file and runs no command, so every mechanical
// step is one agent running exactly one round-op.zsh command (beside this
// file) and returning its stdout. Every decision about what runs next is made
// here, from data: which step follows the loop is taken from the loop's
// `status` alone, and nothing here gives an exit code a meaning of its own.
//
// Every round subagent's result is checked against round-outcome/v1: the
// returned document must equal its outcome file as round-outcome.zsh validate
// reads it, the one validator (ARCHITECTURE.md, Round outcome contract). A
// subagent that returns nothing, or a document that fails that check, is a
// failed step, and the round is not reported clean. An open decision never
// stops the round: it is collected and returned with the other items finished.
//
// args (every path absolute, since a workflow has no filesystem):
//   round, skill_base_dir, work_dir, status_file, worktree_root, tree_id (T)
//   panel_handoff      the handoff-<R>-panel.json the root wrote
//   gate               {dir, kind: "run-gate" | "compound" | "other"} or null
//                      on a round with no gate; dir holds gate.done, gate.pgid,
//                      gate.exit and, for run-gate, gate.json
//   held_gate_attest   on a round with no gate: the attestation the root holds,
//                      or null
//   decide             false to skip the decided pass (default true)
//   risk               true when the risk pass runs this round
//   fix                {grant, guidance, profile_fix_rules,
//                       acceptance_criteria_file}, the fix handoff's root values,
//                       plus profile_fix_rules_body: the body of the profile's
//                       Fix-pass rules heading, which the fix prompt carries
//                       because a subagent cannot load a skill (subagents.md);
//                       required whenever profile_fix_rules is not null
//   loop_argv          the resolve-story-loop.zsh invocation without the
//                      round's --findings-file, --carry-accounting, --risk,
//                      --findings-tree, --gate-attest and --gate-summary
//   gate_wait_calls    wait calls before a wait on the gate, or on the
//                      detached loop, gives up (default 30)
//   gate_wait_s        seconds per wait call (default 540)
//   resume_from        null or absent, or the round's last finished step:
//                      "panel", "decide", "risk" or "loop" (#3452), as
//                      round-op.zsh resume-point names it. Every step at or
//                      before it is not run again: its kept result is read
//                      with round-op.zsh (step-result, or loop without
//                      --start), and one that cannot be read is a failed
//                      step. "loop" requires gate null.
//
// A gate whose heartbeat is silent past its threshold ends the round at the
// gate (#3446): gate-wait reports it, and the result's gate is
// {state: "gate-stalled", leaf: "gate", silent_s}. A round with gate null
// waits on no gate, so it is never reported stalled.
//
// Returns { round, clean, stopped_at, failed_steps, gate, loop, outcomes,
// verdicts, open_decisions, notices, steps }. Once the loop was started, loop
// carries run_dir, the detached run's directory (its loop.pgid), and a state:
// on a failed loop step whose state is loop-pending, unobserved or
// loop-running, the run may still be going, and the root stops that group or
// keeps waiting on it before it re-issues the invocation.

const SIGNAL_EXITS = [124, 129, 130, 137, 143]
// Every round subagent this script starts with agentType is
// development:round-<kind>, one per kind here; none may declare the Agent
// tool (tests/review-round-workflow.bats guards it, #3536).
const KINDS = ['panel', 'decide', 'risk', 'fix']
// The panel's plan and aggregate phases return this request in place of their
// outcome document when reviewers are to be dispatched (#3536).
const PANEL_REQUEST = 'panel-dispatch/v1'
// Dispatch passes per round: the plan's, plus at most one the aggregate asks
// for (the carry re-dispatch or the fallback panel, never both in one round).
const MAX_PANEL_PASSES = 2
const RESUME_STEPS = ['panel', 'decide', 'risk', 'loop']

function shq(s) {
  return "'" + String(s).split("'").join("'\\''") + "'"
}

function canon(v) {
  if (Array.isArray(v)) return '[' + v.map(canon).join(',') + ']'
  if (v && typeof v === 'object') {
    return '{' + Object.keys(v).sort().map(k => JSON.stringify(k) + ':' + canon(v[k])).join(',') + '}'
  }
  return JSON.stringify(v)
}

function parseDoc(text) {
  if (text && typeof text === 'object' && !Array.isArray(text)) return text
  if (typeof text !== 'string') return null
  const a = text.indexOf('{'), b = text.lastIndexOf('}')
  if (a < 0 || b <= a) return null
  try {
    const v = JSON.parse(text.slice(a, b + 1))
    return v && typeof v === 'object' && !Array.isArray(v) ? v : null
  } catch (e) {
    return null
  }
}

// Judge the gate from what it recorded: round protocol steps 4, 5 and 7,
// with delta-rounds.md's selected run. Returns {state, attest, summary_file}.
function judgeGate(kind, recorded, T) {
  if (!recorded || recorded.exit === null || recorded.exit === undefined) return { state: 'no-verdict' }
  if (SIGNAL_EXITS.includes(recorded.exit)) return { state: 'no-verdict' }
  if (recorded.exit !== 0) return { state: 'red' }
  if (kind !== 'run-gate') return { state: 'green', attest: null, summary_file: null }
  const tree = recorded.summary && typeof recorded.summary.tree === 'string' ? recorded.summary.tree : ''
  if (tree === '') return { state: 'green', attest: null, summary_file: null }
  const hex = tree.startsWith('selected:') ? tree.slice('selected:'.length) : tree
  if (hex !== T) return { state: 'drifted', reported_tree: tree }
  return { state: 'green', attest: tree, summary_file: recorded.summary_file || null }
}

// Check every required arg before anything is dispatched, so a missing or
// misspelled one is one error naming it, never a misleading failure after the
// panel ran. Throws on the first bad field.
function checkArgs(A) {
  const bad = (field, why) => { throw new Error(`review-round: bad args.${field}: ${why}`) }
  const isAbs = v => typeof v === 'string' && v.startsWith('/')
  const isPosInt = v => Number.isInteger(v) && v >= 1
  if (!isPosInt(A.round)) bad('round', 'not an integer of 1 or more')
  for (const f of ['skill_base_dir', 'work_dir', 'status_file', 'worktree_root', 'panel_handoff']) {
    if (!isAbs(A[f])) bad(f, 'not an absolute path')
  }
  if (typeof A.tree_id !== 'string' || A.tree_id === '') bad('tree_id', 'not a non-empty string')
  if (A.gate === undefined) bad('gate', 'missing (null on a round with no gate)')
  if (A.gate !== null) {
    if (typeof A.gate !== 'object' || Array.isArray(A.gate)) bad('gate', 'neither null nor an object')
    if (!isAbs(A.gate.dir)) bad('gate.dir', 'not an absolute path')
    if (!['run-gate', 'compound', 'other'].includes(A.gate.kind)) bad('gate.kind', 'not run-gate, compound or other')
  }
  const argv = A.loop_argv
  if (!Array.isArray(argv) || argv.length === 0 || !argv.every(s => typeof s === 'string')) {
    bad('loop_argv', 'not a non-empty array of strings')
  }
  for (const [flag, field] of [['--status-file', 'status_file'], ['--work-dir', 'work_dir']]) {
    const i = argv.indexOf(flag)
    if (i >= 0 && argv[i + 1] !== A[field]) bad('loop_argv', `its ${flag} is not args.${field}`)
  }
  for (const f of ['gate_wait_calls', 'gate_wait_s']) {
    if (A[f] !== undefined && !isPosInt(A[f])) bad(f, 'not a positive integer')
  }
  if (A.resume_from !== undefined && A.resume_from !== null) {
    if (!RESUME_STEPS.includes(A.resume_from)) bad('resume_from', 'not null, panel, decide, risk or loop')
    if (A.resume_from === 'loop' && A.gate !== null) bad('resume_from', 'loop needs gate null')
  }
}

const A = args || {}
checkArgs(A)
const R = A.round
const OP = A.skill_base_dir + '/workflows/round-op.zsh'
// The steps at or before the resume point are finished: never run again.
const RESUME_AT = A.resume_from ? RESUME_STEPS.indexOf(A.resume_from) : -1
const kept = step => RESUME_STEPS.includes(step) && RESUME_STEPS.indexOf(step) <= RESUME_AT
const result = {
  round: R, clean: false, stopped_at: null, failed_steps: [],
  gate: null, loop: null,
  outcomes: { panel: null, decide: null, risk: null, fix: null },
  verdicts: { panel: null, decide: null, risk: null, fix: null },
  open_decisions: [], notices: [], steps: [],
}

function fail(step, reason) {
  result.failed_steps.push({ step, reason })
  if (result.stopped_at === null) result.stopped_at = step
  log(`round ${R}: ${step} failed: ${reason}`)
  return result
}

function stop(step, why) {
  if (result.stopped_at === null) result.stopped_at = step
  log(`round ${R}: stopped at ${step}: ${why}`)
  return result
}

// One mechanical step: an agent runs exactly one command and returns stdout.
async function op(label, phaseTitle, cmd) {
  result.steps.push(label)
  const r = await agent(
    'Run this one command with the Bash tool, exactly as written, in a single call with ' +
      'timeout 600000. Run nothing else and edit no file. Return its exit code and its ' +
      'complete stdout, unchanged. If the call is cut short by a timeout, return exit_code ' +
      '124 and whatever stdout it printed.\n\n' + cmd,
    {
      label, phase: phaseTitle,
      schema: {
        type: 'object',
        properties: { exit_code: { type: 'integer' }, stdout: { type: 'string' } },
        required: ['exit_code', 'stdout'],
      },
    })
  // ok is read from the stdout alone (#3552): round-op.zsh prints a document
  // only when it exits 0, and the number the helper reports can be a field it
  // copied out of that document. exit_code is kept for failure reasons only.
  if (!r || typeof r !== 'object') return { ok: false, exit_code: null, out: null }
  const out = parseDoc(r.stdout)
  return { ok: out !== null, exit_code: r.exit_code, out }
}

// The helper's own report of a failed op, for a failure reason: never read as
// round-op.zsh's exit status, which the workflow cannot see.
function said(res) {
  return Number.isInteger(res.exit_code) ? `helper reported exit ${res.exit_code}` : 'the helper returned nothing'
}

// One round subagent, then its outcome check. Returns the verdict, or null
// after recording the failure. A step at or before the resume point dispatches
// no subagent: its kept result is read and checked the same way.
async function subagent(kind, phaseTitle, handoff, extra) {
  if (kept(kind)) return keptResult(kind, phaseTitle)
  result.steps.push(kind)
  const text = await agent(
    `Your handoff is ${handoff}. <skill-base-dir> is ${A.skill_base_dir}. Run round ${R}'s ` +
      `${kind} step as your agent brief says, working in the handoff's worktree_root. ` +
      'You dispatch no subagent. End by returning your ' +
      'round-outcome/v1 document as the whole of your result: the JSON object only.' +
      (extra ? '\n\n' + extra : ''),
    { label: kind, phase: phaseTitle, agentType: `development:round-${kind}` })
  return checkOutcome(kind, phaseTitle, text)
}

// A round subagent's returned text against its outcome file: the verdict, or
// null after recording the failure.
async function checkOutcome(kind, phaseTitle, text) {
  if (text === null || text === undefined || (typeof text === 'string' && text.trim() === '')) {
    fail(kind, 'the subagent returned nothing')
    return null
  }
  const returned = parseDoc(text)
  const res = await op(`${kind}-result`, phaseTitle,
    `${shq(OP)} step-result --work-dir ${shq(A.work_dir)} --round ${R} --kind ${kind}`)
  if (!res.ok || !res.out) {
    fail(kind, `could not read the ${kind} step's result (${said(res)})`)
    return null
  }
  if (!returned) {
    fail(kind, 'the subagent returned no JSON document')
    return null
  }
  const doc = res.out.outcome
  if (!doc) {
    fail(kind, `its outcome file is not a valid round-outcome/v1 document: ${res.out.outcome_error}`)
    return null
  }
  if (canon(doc) !== canon(returned)) {
    fail(kind, 'the returned document is not its validated outcome file')
    return null
  }
  result.outcomes[kind] = doc
  for (const d of doc.open_decisions) result.open_decisions.push(Object.assign({ kind }, d))
  for (const n of doc.notices) result.notices.push(n)
  if (doc.status !== 'verdict_written') {
    fail(kind, 'the subagent wrote no verdict')
    return null
  }
  if (!res.out.verdict) {
    fail(kind, `its verdict could not be read: ${res.out.verdict_error}`)
    return null
  }
  result.verdicts[kind] = res.out.verdict
  return res.out.verdict
}

// One phase of the panel step: a round-panel subagent that plans or
// aggregates, and dispatches nothing.
function panelPhase(phaseName, pass, replies) {
  let prompt = `Your handoff is ${A.panel_handoff}. <skill-base-dir> is ${A.skill_base_dir}. ` +
    `Run round ${R}'s panel step, its ${phaseName} phase` +
    (phaseName === 'aggregate' ? ` after dispatch pass ${pass}` : '') +
    ', as your agent brief says, working in the handoff\'s worktree_root. You dispatch no ' +
    'subagent: this workflow dispatches every reviewer you list. End by returning, as the whole ' +
    `of your result and the JSON object only, either the ${PANEL_REQUEST} request your brief ` +
    'names, when it lists reviewers to dispatch, or your round-outcome/v1 document.'
  if (replies) {
    prompt += '\n\nThe reviewers\' replies, every dispatch pass of this round in order, each under ' +
      'its own header line:'
    for (const r of replies) {
      const body = typeof r.reply === 'string' && r.reply.trim() !== '' ? r.reply
        : (r.reply && typeof r.reply === 'object' ? JSON.stringify(r.reply) : '(returned nothing)')
      prompt += `\n\n=== reviewer ${r.id} (${r.agent_type}), dispatch pass ${r.pass} ===\n${body}`
    }
  }
  return agent(prompt, {
    label: phaseName === 'plan' ? 'panel-plan' : 'panel',
    phase: 'Panel', agentType: 'development:round-panel',
  })
}

// The panel step (#3536): plan, dispatch, aggregate, and at most one more
// dispatch pass the aggregate asks for. Returns the panel verdict, or null
// after recording the failure.
async function runPanel() {
  if (kept('panel')) return keptResult('panel', 'Panel')
  result.steps.push('panel')
  const replies = []
  let text = await panelPhase('plan', 0, null)
  for (let pass = 1; ; pass++) {
    const req = parseDoc(text)
    if (!req || req.schema !== PANEL_REQUEST) break
    if (pass > MAX_PANEL_PASSES) {
      fail('panel', `the aggregate asked for dispatch pass ${pass}; a round dispatches at most ` +
        `${MAX_PANEL_PASSES}, so the carry re-dispatch and the fallback panel each run at most once`)
      return null
    }
    const d = await op('panel-dispatch', 'Panel',
      `${shq(OP)} panel-dispatch --work-dir ${shq(A.work_dir)} --round ${R} --pass ${pass}`)
    if (!d.ok || !d.out || !d.out.dispatch) {
      const why = d.out && d.out.error ? d.out.error : said(d)
      fail('panel', `dispatch pass ${pass}'s reviewer list could not be read: ${why}`)
      return null
    }
    const listed = d.out.dispatch.reviewers
    const got = await parallel(listed.map(r => () => agent(
      `Read the file ${r.prompt_file} with the Read tool: its whole text is your prompt for ` +
        `review round ${R}. Follow it exactly, and return your complete reply as it asks.`,
      { label: `reviewer:${r.id}`, phase: 'Panel', agentType: r.agent_type })))
    listed.forEach((r, i) => replies.push({ pass, id: r.id, agent_type: r.agent_type, reply: got[i] }))
    log(`round ${R}: panel dispatch pass ${pass}: ${listed.length} reviewer(s)`)
    text = await panelPhase('aggregate', pass, replies)
  }
  return checkOutcome('panel', 'Panel', text)
}

// A finished step's kept result, read with step-result: one it cannot read,
// or one with no verdict, is a failed step.
async function keptResult(kind, phaseTitle) {
  const res = await op(`${kind}-result`, phaseTitle,
    `${shq(OP)} step-result --work-dir ${shq(A.work_dir)} --round ${R} --kind ${kind}`)
  const doc = res.ok && res.out ? res.out.outcome : null
  if (!doc || doc.status !== 'verdict_written' || !res.out.verdict) {
    const why = res.out ? (res.out.outcome_error || res.out.verdict_error || 'no verdict') : said(res)
    fail(kind, `its kept result could not be read: ${why}`)
    return null
  }
  result.outcomes[kind] = doc
  for (const d of doc.open_decisions) result.open_decisions.push(Object.assign({ kind }, d))
  for (const n of doc.notices) result.notices.push(n)
  result.verdicts[kind] = res.out.verdict
  return res.out.verdict
}

async function writeHandoffs(label, phaseTitle, objs) {
  const res = await op(label, phaseTitle,
    `${shq(OP)} write-handoffs --work-dir ${shq(A.work_dir)} --json ${shq(JSON.stringify(objs))}`)
  if (!res.ok || !res.out) return fail(label, said(res)) && false
  if (res.out.error) return fail(label, res.out.error) && false
  return true
}

function common(kind) {
  return {
    schema: 'round-handoff/v1', kind, round: R, tree_id: A.tree_id,
    work_dir: A.work_dir, status_file: A.status_file, worktree_root: A.worktree_root,
  }
}

const WAIT_CALLS = A.gate_wait_calls || 30
const WAIT_S = A.gate_wait_s || 540

async function waitForGate() {
  phase('Gate')
  const calls = WAIT_CALLS
  const secs = WAIT_S
  for (let i = 0; i < calls; i++) {
    const r = await op('gate-wait', 'Gate',
      `${shq(OP)} gate-wait --gate-dir ${shq(A.gate.dir)} --max-s ${secs}`)
    const state = r.out && r.out.state
    if (state === 'gate-done') return true
    if (state === 'gate-gone') {
      result.gate = { state: 'gate-gone' }
      stop('gate', 'the gate process group ended without gate.done')
      return false
    }
    // A gate whose heartbeat has been silent past its fixed threshold (#3446):
    // the round ends here, and the party that reads the result recovers it.
    if (state === 'gate-stalled' && Number.isInteger(r.out.silent_s)) {
      result.gate = { state: 'gate-stalled', leaf: r.out.leaf || 'gate', silent_s: r.out.silent_s }
      stop('gate', `the gate's heartbeat has been silent for ${r.out.silent_s}s`)
      return false
    }
    if (state !== 'gate-pending') {
      result.gate = { state: 'unobserved' }
      fail('gate', `gate-wait returned no state (${said(r)})`)
      return false
    }
  }
  result.gate = { state: 'gate-pending' }
  stop('gate', `the gate was still running after ${calls} waits`)
  return false
}

// ---- Panel (step 3), then the gate (steps 4, 5 and 7) ----
phase('Panel')
if (A.gate) result.gate = { state: 'unobserved' }
const panel = await runPanel()
if (!panel) return result
if (panel.outcome !== 'ok') return stop('panel', `the panel verdict is ${panel.outcome} / ${panel.cause}`)
if (A.gate) {
  if (!(await waitForGate())) return result
  const g = await op('gate-read', 'Gate', `${shq(OP)} gate-read --gate-dir ${shq(A.gate.dir)}`)
  if (!g.ok || !g.out) return fail('gate', `could not read the gate's record (${said(g)})`)
  result.gate = judgeGate(A.gate.kind, g.out, A.tree_id)
  if (result.gate.state !== 'green') return stop('gate', `the gate is ${result.gate.state}`)
}

const attest = A.gate ? result.gate.attest : (A.held_gate_attest || null)
const summaryFile = A.gate ? result.gate.summary_file : null
const aggregate = panel.aggregate_findings_file

// ---- Decide, then risk: both before the loop invocation ----
const handoffs = []
if (A.decide !== false && !kept('decide')) {
  handoffs.push(Object.assign(common('decide'), {
    aggregate_findings_file: aggregate, retired_file: A.work_dir + '/decides-retired.txt',
  }))
}
if (A.risk && !kept('risk')) handoffs.push(Object.assign(common('risk'), { aggregate_findings_file: aggregate }))
if (handoffs.length) {
  phase('Decide')
  if (!(await writeHandoffs('handoffs', 'Decide', handoffs))) return result
}
if (A.decide !== false) {
  const v = await subagent('decide', 'Decide', A.work_dir + `/handoff-${R}-decide.json`)
  if (!v) return result
  if (v.outcome !== 'ok') return stop('decide', `the decide verdict is ${v.outcome} / ${v.cause}`)
}
let riskFile = null
if (A.risk) {
  phase('Risk')
  const v = await subagent('risk', 'Risk', A.work_dir + `/handoff-${R}-risk.json`)
  if (!v) return result
  if (v.outcome !== 'ok') return stop('risk', `the risk verdict is ${v.outcome} / ${v.cause}`)
  riskFile = v.risk_file
}

// ---- Consolidate (step 5): one loop invocation ----
phase('Consolidate')
const argv = (A.loop_argv || []).slice()
argv.push('--findings-file', aggregate)
if (panel.carry_accounting_file) argv.push('--carry-accounting', panel.carry_accounting_file)
if (riskFile) argv.push('--risk', riskFile)
argv.push('--findings-tree', A.tree_id)
if (attest) argv.push('--gate-attest', attest)
if (summaryFile) argv.push('--gate-summary', summaryFile)
// Detached like the gate, since a loop that runs the whole suite outlives any
// one Bash call: --start launches it, each later call only waits on it.
const loopDir = A.work_dir + `/loop-${R}`
const loopBase = `${shq(OP)} loop --status-file ${shq(A.status_file)} ` +
  `--run-dir ${shq(loopDir)} --max-s ${WAIT_S}`
const loopStart = `${loopBase} --start -- ${argv.map(shq).join(' ')}`
const state = r => r.out && r.out.state
let lr = null
// A finished loop is not started again: its kept run is read without --start.
if (kept('loop')) lr = await op('loop-result', 'Consolidate', loopBase)
for (let attempt = 0; !kept('loop') && attempt < 2; attempt++) {
  if (attempt) log(`round ${R}: the loop invocation was cut short; re-issuing it once`)
  lr = await op('loop', 'Consolidate', loopStart)
  for (let i = 1; i < WAIT_CALLS && state(lr) === 'loop-pending'; i++) {
    lr = await op('loop-wait', 'Consolidate', loopBase)
  }
  const cut = state(lr) === 'loop-gone' || (state(lr) === 'loop-done' && SIGNAL_EXITS.includes(lr.out.exit_code))
  if (!cut) break
}
// Every return from here carries the run's handle, so a loop still running
// after a failed step is one the root can stop or keep waiting on.
result.loop = Object.assign({}, state(lr) ? lr.out : { state: 'unobserved' }, { run_dir: loopDir })
if (state(lr) === 'loop-pending') return fail('loop', `the loop was still running after ${WAIT_CALLS} waits`)
if (kept('loop') && (!lr.ok || state(lr) !== 'loop-done' || typeof lr.out.status !== 'string')) {
  return fail('loop', `its kept result could not be read (${said(lr)}, state ${state(lr) || 'none'})`)
}
if (!lr.ok || state(lr) !== 'loop-done' || typeof lr.out.status !== 'string') {
  const why = lr.out && lr.out.stderr_reason ? `: ${lr.out.stderr_reason}` : ''
  return fail('loop', `no loop status (${said(lr)}, state ${state(lr) || 'none'})${why}`)
}

// ---- Fix: taken from the loop's status alone ----
// Only these statuses hand the root a finished round. Every other one, ERROR,
// STALE_FINDINGS or a status not on the list, needs a recovery and stops the
// round here, before the fix section, so it is never reported clean.
const FINISHED_STATUSES = [
  'CONVERGED', 'AWAITING_FIX', 'BUDGET_EXHAUSTED',
  'ESCALATE_CONFLICT', 'ESCALATE_NO_CONVERGENCE', 'ESCALATE_AMBIGUOUS',
]
if (!FINISHED_STATUSES.includes(result.loop.status)) {
  return stop('loop', `the loop status is ${result.loop.status}`)
}
// An AWAITING_FIX with zero blockers is the closing-sweep promotion, unless
// the loop's whole-suite run was red (#2926, suite_red): that one is the
// root's in-session red-gate fix, never the zero arm, so the round is not clean.
if (result.loop.status === 'AWAITING_FIX') {
  if (!Number.isInteger(result.loop.blocking)) {
    return fail('loop', `AWAITING_FIX without a blocking count (${JSON.stringify(result.loop.blocking)})`)
  }
  if (result.loop.blocking === 0 && result.loop.suite_red === true) {
    return stop('red-suite', 'no blockers, but the whole suite is red (#2926): fix it in-session, ' +
      'never re-pass the held --gate-attest')
  }
}
if (result.loop.status === 'AWAITING_FIX' && result.loop.blocking > 0) {
  phase('Fix')
  const f = A.fix || {}
  const fixHandoff = Object.assign(common('fix'), {
    trigger: 'awaiting-fix',
    grant: f.grant === undefined ? null : f.grant,
    guidance: f.guidance === undefined ? null : f.guidance,
    rule2_mandatory: result.loop.rule2_mandatory === true,
    profile_fix_rules: f.profile_fix_rules === undefined ? null : f.profile_fix_rules,
    changelist: A.work_dir + `/changelist-${R}.json`,
    acceptance_criteria_file: f.acceptance_criteria_file === undefined ? null : f.acceptance_criteria_file,
  })
  let rules = null
  if (fixHandoff.profile_fix_rules !== null) {
    if (typeof f.profile_fix_rules_body !== 'string' || f.profile_fix_rules_body.trim() === '') {
      return fail('fix', 'profile_fix_rules is set but its body is missing, so the prompt cannot carry it')
    }
    rules = `The profile's Fix-pass rules (${fixHandoff.profile_fix_rules}):\n\n${f.profile_fix_rules_body}`
  }
  if (!(await writeHandoffs('fix-handoff', 'Fix', [fixHandoff]))) return result
  const v = await subagent('fix', 'Fix', A.work_dir + `/handoff-${R}-fix.json`, rules)
  if (!v) return result
  if (v.outcome !== 'ok') return stop('fix', `the fix verdict is ${v.outcome} / ${v.cause}`)
  // A fix that changed nothing is report-and-stop too, unless it parked every
  // blocker (reference/review-loop/subagents.md).
  const allParked = Array.isArray(v.parked) && v.parked.length >= result.loop.blocking
  if ((v.fix_applied === false || v.files_changed === 0) && !allParked) {
    return stop('fix', 'the fix changed nothing and parked fewer than every blocker')
  }
}

result.clean = result.failed_steps.length === 0 && result.stopped_at === null
log(`round ${R}: done, loop status ${result.loop.status}${result.open_decisions.length
  ? `, ${result.open_decisions.length} open decision(s)` : ''}`)
return result
