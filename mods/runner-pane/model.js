// 러너 옆 패널의 순수 함수: 제목·이름표·세션 짝짓기·구역 나누기. tests/runner-pane.sh가 node로 검사한다(JSX·$ 없이). 타입은 옆의 model.d.ts에 둔다.

export function duration(seconds) {
  const s = Math.max(0, Math.floor(seconds))
  if (s < 60) return `${s}s`
  if (s < 3600) return `${Math.floor(s / 60)}m`
  if (s < 86400) return `${Math.floor(s / 3600)}h${String(Math.floor((s % 3600) / 60)).padStart(2, '0')}m`
  return `${Math.floor(s / 86400)}d${Math.floor((s % 86400) / 3600)}h`
}

/**
 * 앞의 이슈 키("ABC-12:", "이슈 #7:")와 끝의 저장소 표기("(widget)")를 뗀다. 둘 다 이름표와 구역 제목에 이미 있다.
 */
export function cleanTitle(raw, project) {
  // 자동 버그 수정(autofix) 런의 요청 첫 줄은 에이전트용 안내라 제목이 아니다.
  if (raw.startsWith('아래 에러 본문은')) return ''
  const title = raw.trim().replace(/^(?:(?:이슈\s*)?#\d+|[A-Z][A-Z0-9]*-\d+)\s*:?\s+/, '')
  const tail = ` (${project})`
  return project && title.endsWith(tail) ? title.slice(0, -tail.length) : title
}

export function labelOf(run) {
  if (run.ref) return /^\d+$/.test(run.ref) ? `#${run.ref}` : run.ref
  const base = run.repo.split('/').filter(Boolean).pop() ?? run.repo
  const tail = `-${run.project}`
  return run.project && base.length > tail.length && base.endsWith(tail) ? base.slice(0, -tail.length) : base
}

/**
 * pid의 조상(자기 포함) 중 조건에 맞는 첫 pid.
 */
function ancestor(pid, parents, match) {
  let current = pid
  for (let i = 0; current > 1 && i < 64; i++) {
    if (match(current)) return current
    current = parents.get(current) ?? 0
  }
  return 0
}

/**
 * 런을 쥔 세션. 러너가 기록한 세션 → 러너의 조상 → 같은 worktree의 세션(추정) 순이다.
 * 러너가 노드마다 띄우는 claude는 같은 worktree에 있어도 러너의 자손이라 주인이 아니다.
 */
export function ownerOf(run, agents, parents) {
  const recorded = run.session && agents.find(a => a.sessionId === run.session?.id)
  if (recorded) return { ...recorded, guessed: false }
  const pid = run.pid ?? 0
  const holder = ancestor(pid, parents, p => agents.some(a => a.pid === p))
  const parent = agents.find(a => holder > 0 && a.pid === holder)
  if (parent) return { ...parent, guessed: false }
  const near = agents.filter(a => a.cwd === run.repo && !(pid > 1 && ancestor(a.pid, parents, p => p === pid)))
  const guess = near.find(a => a.kind === 'background') ?? near[0]
  return guess ? { ...guess, guessed: true } : null
}

export function groupRuns(runs, project) {
  const isBroken = r => r.kind === 'gone' || r.kind === 'unknown'
  const fresh = runs.filter(r => !r.old)
  const healthy = fresh.filter(r => !isBroken(r))
  const others = new Map()
  for (const r of healthy) if (r.project !== project) others.set(r.project, [...(others.get(r.project) ?? []), r])
  return {
    here: healthy.filter(r => r.project === project),
    others: [...others.entries()],
    broken: fresh.filter(isBroken),
    old: runs.filter(r => r.old),
  }
}

export function quote(value) {
  return `'${value.replace(/'/g, `'\\''`)}'`
}

/**
 * 백그라운드 세션에 붙는 명령. 세션 목록은 계정 폴더마다 따로라 그 세션의 폴더를 넘긴다.
 */
export function attachCommand(agent) {
  const env = agent.configDir ? `CLAUDE_CONFIG_DIR=${quote(agent.configDir)}` : 'env -u CLAUDE_CONFIG_DIR'
  return `${env} claude attach ${quote(agent.id)}`
}
