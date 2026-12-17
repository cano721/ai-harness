// 러너 옆 패널(register.tsx)이 쓰는 값의 계약. 런 모양은 workflow-driver.sh ps --json의 출력이다.
export type RunKind = 'active' | 'quiet' | 'approval' | 'decision' | 'gone' | 'unknown'

export type Agent = {
  pid: number
  id: string
  sessionId: string
  cwd: string
  kind: string
  status: string
  waitingFor: string
  configDir: string
}

export type Owner = Agent & { guessed: boolean }

export type Run = {
  project: string
  last_activity: number
  kind: RunKind
  old: boolean
  repo: string
  id: string
  workflow: string
  node: string
  node_since: number | null
  ref: string
  limit_resume: string
  pid: number | null
  session: { id: string; config_dir: string; terminal: string } | null
  title: string
}

export type PaneRun = Run & { owner: Owner | null }

export type Snapshot = { project: string; runs: PaneRun[]; at: number; error: string }

declare module 'claude-code' {
  interface PluginState {
    'ai-harness': { runnerPane: Shaped<Snapshot | null>; runnerPaneOpen: string[] }
  }
}
