// 러너 옆 패널(#1242): 이 머신의 그래프 러너 런을 Claude Code 안의 패널로 보이고, 런을 쥔 세션으로 이동한다.
// 데이터는 workflow-driver.sh ps --json 하나다 — 상태 표시줄(ps --line)과 같은 판정이다.
// 패널이 화면에 있을 때만 주기적으로 읽는다. 세션마다 모듈이 뜨므로 닫힌 패널이 프로세스를 띄우면 세션 수만큼 부하가 된다.
import { atom, read, update } from 'claude-code'
import type { EngineInterface, Register, Timer } from 'claude-code'

import { attachCommand, cleanTitle, duration, groupRuns, labelOf, ownerOf, quote } from './model.js'
import type { Agent, Owner, PaneRun, Run, RunKind, Snapshot } from './types'

const PANE = 'runner-pane'
const TITLE = '러너'
const POLL_MS = 15_000

const snapshot = atom({ plugin: 'ai-harness', key: 'runnerPane' } as const, null, { shape: 'runner-pane-1' })
const expanded = atom({ plugin: 'ai-harness', key: 'runnerPaneOpen' } as const, [])

const LOOK: Record<RunKind, { mark: string; color: 'success' | 'subtle' | 'warning' | 'error' | 'inactive'; note: string }> = {
  active: { mark: '▶', color: 'success', note: '' },
  quiet: { mark: '…', color: 'subtle', note: ' 조용함' },
  approval: { mark: '⏸', color: 'warning', note: ' 승인 대기' },
  decision: { mark: '⏸', color: 'warning', note: ' 결정 대기' },
  gone: { mark: '⚠', color: 'error', note: ' 러너 꺼짐' },
  unknown: { mark: '?', color: 'inactive', note: ' 러너 미상' },
}

let isReading = false
let timer: Timer | undefined
let waiting = new Set<string>()

async function stdoutOf($: EngineInterface, argv: string[], timeoutMs: number): Promise<string> {
  const ran = await $.process.run(argv, { timeoutMs })
  if (ran.exitCode !== 0) throw new Error(ran.stderr.trim().split('\n')[0] || `${argv[0]} exit ${ran.exitCode}`)
  return ran.stdout
}

function driverOf($: EngineInterface): string {
  return `${$.plugin.root}/templates/workflow-driver/workflow-driver.sh`
}

// 계정 폴더마다 세션 목록이 따로다. 읽지 못한 폴더는 건너뛴다(로그인 만료·지워진 폴더).
async function agentsOf($: EngineInterface, dir: string): Promise<Agent[]> {
  const env = dir ? [`CLAUDE_CONFIG_DIR=${dir}`] : ['-u', 'CLAUDE_CONFIG_DIR']
  try {
    const list: unknown = JSON.parse(await stdoutOf($, ['env', ...env, 'claude', 'agents', '--json'], 10_000))
    if (!Array.isArray(list)) return []
    return (list as Partial<Agent>[]).map(a => ({
      pid: a.pid ?? 0,
      id: a.id ?? '',
      sessionId: a.sessionId ?? '',
      cwd: a.cwd ?? '',
      kind: a.kind ?? '',
      status: a.status ?? '',
      waitingFor: a.waitingFor ?? '',
      configDir: dir,
    }))
  } catch {
    return []
  }
}

async function parentsOf($: EngineInterface): Promise<Map<number, number>> {
  const parents = new Map<number, number>()
  const out = await stdoutOf($, ['ps', '-Ao', 'pid=,ppid='], 10_000).catch(() => '')
  for (const line of out.split('\n')) {
    const [pid, ppid] = line.trim().split(/\s+/)
    if (pid && ppid) parents.set(Number(pid), Number(ppid))
  }
  return parents
}

async function refresh($: EngineInterface): Promise<Snapshot> {
  const at = Math.floor((await $.clock.now()) / 1000)
  let next: Snapshot
  try {
    const listed = JSON.parse(await stdoutOf($, ['bash', driverOf($), 'ps', '--json'], 60_000)) as { project: string; config_dir: string; runs: Run[] }
    const dirs = new Set([listed.config_dir, ...listed.runs.flatMap(r => (r.session && !r.old ? [r.session.config_dir] : []))])
    const hasRuns = listed.runs.some(r => !r.old)
    const agents = hasRuns ? (await Promise.all([...dirs].map(dir => agentsOf($, dir)))).flat() : []
    const parents = agents.length > 0 ? await parentsOf($) : new Map<number, number>()
    const runs: PaneRun[] = listed.runs.map(r => ({ ...r, owner: r.old ? null : ownerOf(r, agents, parents) }))
    next = { project: listed.project, runs, at, error: '' }
  } catch (error) {
    const before = await read($, snapshot)
    next = { project: before?.project ?? '', runs: before?.runs ?? [], at: before?.at ?? at, error: String(error).slice(0, 160) }
  }
  await update($, snapshot, () => next)
  return next
}

async function poll($: EngineInterface): Promise<void> {
  if (isReading || !(await $.ui.panes()).some(p => p.id === PANE && p.isPlaced)) return
  isReading = true
  try {
    announceWaiting($, (await refresh($)).runs)
  } finally {
    isReading = false
  }
}

// 런을 쥔 세션이 입력을 기다리기 시작하면 한 번 알린다.
function announceWaiting($: EngineInterface, runs: PaneRun[]): void {
  const now = new Set<string>()
  for (const r of runs) {
    if (r.owner?.status !== 'waiting') continue
    now.add(r.id)
    if (!waiting.has(r.id)) $.ui.toast(`${labelOf(r)} 세션이 입력을 기다립니다`)
  }
  waiting = now
}

// 이 프로젝트에 움직이는 런이 있을 때만 세션 시작에 연다. ~/.ai-harness/config의 HM_RUNNER_PANE=0이면 /runs로만 연다.
async function openAtStart($: EngineInterface): Promise<void> {
  const script = 'sed -n "s/^[[:space:]]*\\(export[[:space:]]*\\)\\{0,1\\}HM_RUNNER_PANE=[\\"\']\\{0,1\\}\\([^\\"\'[:space:]]*\\).*/\\2/p" "${HARNESS_METRICS_DIR:-$HOME/.ai-harness}/config" 2>/dev/null | tail -n 1'
  if ((await stdoutOf($, ['sh', '-c', script], 5_000).catch(() => '')).trim() === '0') return
  const { project, runs } = await refresh($)
  if (groupRuns(runs, project).here.length > 0) await $.ui.open({ id: PANE, title: TITLE })
}

type OrcaReply = { ok?: boolean; error?: { message?: string }; result?: { worktrees?: { path?: string; agents?: { address?: string; hasLivePty?: boolean }[] }[] } }

async function orca($: EngineInterface, args: string[]): Promise<OrcaReply | null> {
  try {
    const ran = await $.process.run(['orca', ...args, '--json'], { timeoutMs: 15_000 })
    return JSON.parse(ran.stdout) as OrcaReply
  } catch {
    return null
  }
}

// 새 Orca 탭에서 명령을 돌린다. Orca가 없거나 탭을 열지 못하면 명령을 클립보드에 넣고 알린다.
async function runInTab($: EngineInterface, cwd: string, title: string, command: string): Promise<void> {
  for (const where of new Set([cwd, await $.session.cwd()])) {
    const made = await orca($, ['terminal', 'create', '--worktree', `path:${where}`, '--title', title, '--command', command, '--focus'])
    if (made?.ok) return
  }
  await $.ui.copy({ text: command })
  $.ui.toast('터미널 탭을 열지 못해 명령을 복사했습니다. 터미널에 붙여 넣으세요')
}

async function goToSession($: EngineInterface, run: PaneRun): Promise<void> {
  const { owner } = run
  if (owner?.kind === 'background' && owner.id) return runInTab($, run.repo, labelOf(run), attachCommand(owner))
  // 기록된 터미널은 그 세션이 살아 있을 때만 믿는다. 없으면 그 worktree의 에이전트 탭이 하나일 때만 간다.
  let tab = owner && !owner.guessed && run.session?.id === owner.sessionId ? run.session.terminal : ''
  if (!tab) {
    const listed = await orca($, ['worktree', 'ps'])
    const tabs = listed?.result?.worktrees?.find(w => w.path === run.repo)?.agents?.filter(a => a.hasLivePty && a.address) ?? []
    tab = tabs.length === 1 ? (tabs[0]?.address ?? '') : ''
  }
  if (tab && (await orca($, ['terminal', 'switch', '--terminal', tab]))?.ok) return
  $.ui.toast(owner ? `${labelOf(run)} 세션의 탭을 찾지 못했습니다 (PID ${owner.pid})` : `${labelOf(run)}을 띄운 세션이 없습니다. 따라보기로 진행을 보세요`)
}

function followRun($: EngineInterface, run: Run): Promise<void> {
  return runInTab($, run.repo, `watch ${labelOf(run)}`, `bash ${quote(driverOf($))} watch --run ${quote(run.id)} --repo ${quote(run.repo)}`)
}

function sessionText(owner: Owner | null): string {
  if (!owner) return '세션 없음'
  const kind = owner.kind === 'background' ? '백그라운드 세션' : '대화형 세션'
  const status = owner.status === 'busy' ? '작업 중' : owner.status === 'waiting' ? '입력 대기' : '쉬는 중'
  return `${kind} ${status}${owner.guessed ? ' (추정)' : ''}`
}

export const register: Register = on => {
  on('session.start', async ($, e, next) => {
    if (!e.isInteractive) return next(e)
    await $.command.register({ name: 'runs', description: '러너 진행을 옆 패널로 연다' })
    timer?.cancel()
    timer = $.clock.every(POLL_MS, () => void poll($).catch(() => undefined))
    void openAtStart($).catch(() => undefined)
    return next(e)
  })

  on('command.run', { command: 'runs' }, async $ => {
    await $.ui.open({ id: PANE, title: TITLE, focus: true })
    void poll($).catch(() => undefined)
    return { text: '러너 패널을 열었습니다.' }
  })

  on('ui.render', { component: 'Pane', requestId: PANE }, async ($, e) => {
    const { Box, Button, Text } = $.ui.resolve(e)
    const snap = await read($, snapshot)
    if (!snap) return <Text dimColor>러너 상태를 읽는 중…</Text>
    const now = Math.floor((await $.clock.now()) / 1000)
    const open = await read($, expanded)
    const { here, others, broken, old } = groupRuns(snap.runs, snap.project)

    const row = (run: PaneRun, isForeign = false) => {
      const look = LOOK[run.kind]
      const isOpen = open.includes(run.id)
      const isWaiting = run.owner?.status === 'waiting'
      const title = cleanTitle(run.title, run.project)
      return (
        <Box key={run.id} flexDirection="column">
          <Button
            key={`row-${run.id}`}
            plain
            onPress={() => update($, expanded, ids => (ids.includes(run.id) ? ids.filter(id => id !== run.id) : [...ids, run.id].slice(-50)))}
          >
            <Box flexDirection="column">
              <Box gap="sm">
                <Text color={look.color}>{look.mark}</Text>
                <Text bold wrap="truncate">
                  {labelOf(run)}
                  {isForeign ? ` (${run.project})` : ''}
                </Text>
                <Text dimColor wrap="truncate">
                  {run.node} {run.node_since ? duration(now - run.node_since) : '-'} · {duration(now - run.last_activity)} 전{look.note}
                  {run.limit_resume ? ` · 한도 대기, ${run.limit_resume} 재개` : ''}
                </Text>
                <Box flexShrink={0}>
                  <Text>{isOpen ? '▾' : '▸'}</Text>
                </Box>
              </Box>
              {title ? (
                <Text dimColor wrap={isOpen ? 'wrap' : 'truncate'}>
                  {'  '}
                  {title}
                </Text>
              ) : null}
              {isOpen || isWaiting ? (
                <Text color={isWaiting ? 'warning' : 'subtle'} wrap="truncate">
                  {'  '}
                  {sessionText(run.owner)}
                </Text>
              ) : null}
              {isOpen ? (
                <Text dimColor wrap="wrap">
                  {'  '}
                  {run.workflow} · {run.id} · {run.repo}
                </Text>
              ) : null}
            </Box>
          </Button>
          {isOpen ? (
            <Box gap="sm">
              <Text>{'  '}</Text>
              {run.owner ? <Button key={`go-${run.id}`} label="이동" onPress={() => goToSession($, run)} /> : null}
              <Button key={`watch-${run.id}`} label="따라보기" onPress={() => followRun($, run)} />
            </Box>
          ) : null}
        </Box>
      )
    }

    return (
      <Box flexDirection="column" gap="sm">
        <Box flexDirection="column">
          <Text bold>이 저장소 · {snap.project}</Text>
          {here.length === 0 ? <Text dimColor>진행 중인 런 없음</Text> : here.map(r => row(r))}
        </Box>
        {others.map(([project, runs]) => (
          <Box key={`project-${project}`} flexDirection="column">
            <Text bold>{project}</Text>
            {runs.map(r => row(r))}
          </Box>
        ))}
        {broken.length > 0 ? (
          <Box flexDirection="column">
            <Text bold color="error">
              끊김 {broken.length}
            </Text>
            {broken.map(r => row(r, true))}
          </Box>
        ) : null}
        {old.length > 0 ? (
          <Box flexDirection="column">
            <Text dimColor>낡음 {old.length} · 오래 활동 없음</Text>
            {old.map(r => row(r, true))}
          </Box>
        ) : null}
        <Text dimColor wrap="wrap">
          {duration(now - snap.at)} 전 갱신{snap.error ? ` · 읽기 실패: ${snap.error}` : ''}
        </Text>
      </Box>
    )
  })
}
