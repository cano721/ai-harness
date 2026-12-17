// 패널 모듈 검사: claude plugin test <저장소 루트>. claude 실행 파일이 필요해 tests/run.sh와 CI에서는 돌지 않는다.
import { expect, mock, test } from 'claude-code/testing'

const PANE = {
  plugin: 'ai-harness',
  component: 'Pane',
  requestId: 'runner-pane',
  surface: 'terminal',
  props: { title: '러너', isFocused: false, bodyColumns: 60, placement: 'dock', scroll: { offset: 0, bodyRows: 40 }, view: {} },
} as const

const run = (over: object) => ({
  project: 'widget', last_activity: 1000, kind: 'active', old: false, repo: '/w/widget', id: 'r1', workflow: 'feature', node: 'deliver',
  node_since: 900, ref: '7', limit_resume: '', pid: 50, session: { id: 's1', config_dir: '/acct-b', terminal: '' }, title: '이슈 #7: 긴 제목', ...over,
})

test('opens for this project, shows the run, and attaches to its session', async ($, on) => {
  mock.clock(on, { now: 1_000_000 })
  const ran: string[][] = []
  const opened: string[] = []
  on('command.register', () => ({ value: { command: 'runs' } }))
  on('session.start', (_, e) => ({ cwd: e.cwd }))
  on('session.cwd', () => ({ value: '/w/widget' }))
  on('ui.open', (_, e) => {
    opened.push(e.id)
    return { value: { isPlaced: true } }
  })
  on('process.run', (_, e) => {
    const argv = [...e.argv]
    ran.push(argv)
    const line = argv.join(' ')
    const stdout = line.includes('ps --json')
      ? JSON.stringify({ project: 'widget', config_dir: '/acct-a', runs: [run({}), run({ id: 'r2', project: 'other', ref: '', repo: '/w/other', kind: 'gone', title: '' })] })
      : line.includes('CLAUDE_CONFIG_DIR=/acct-b claude agents')
        ? JSON.stringify([{ pid: 30, id: 'ab12', sessionId: 's1', cwd: '/w/widget', kind: 'background', status: 'waiting' }])
        : line.startsWith('orca') ? '{"ok":true}' : line.includes('claude agents') ? '[]' : ''
    return { value: { exitCode: 0, stdout, stderr: '', isStdoutTruncated: false, isStderrTruncated: false } }
  })

  await $.session.start({ cwd: '/w/widget', surface: 'terminal', isInteractive: true })
  for (let i = 0; i < 50 && opened.length === 0; i++) await Promise.resolve()
  const ui = await $.ui.mount(PANE)
  expect((await ui.find({ type: 'Text', text: /긴 제목/ }))?.text).toContain('긴 제목')
  expect((await ui.find({ type: 'Text', text: /입력 대기/ }))?.text).toContain('백그라운드 세션 입력 대기')
  expect((await ui.find({ type: 'Text', text: /끊김/ }))?.text).toContain('1')

  // 접힌 항목도 누를 수 있다는 표시가 보이고, 누르면 그 항목만 펼침 표시로 바뀐다.
  expect((await ui.findAll({ type: 'Text', text: /^▸$/ })).length).toBe(2)
  expect((await ui.findAll({ type: 'Text', text: /^▾$/ })).length).toBe(0)
  await ui.press({ key: 'row-r1' })
  expect((await ui.findAll({ type: 'Text', text: /^▸$/ })).length).toBe(1)
  expect((await ui.findAll({ type: 'Text', text: /^▾$/ })).length).toBe(1)

  await ui.press({ key: 'go-r1' })
  const attach = ran.find(argv => argv.includes('create'))
  expect(attach?.join(' ')).toContain("CLAUDE_CONFIG_DIR='/acct-b' claude attach 'ab12'")
  await ui.unmount()
})

test('a recorded interactive session is reached by its own terminal tab', async ($, on) => {
  mock.clock(on, { now: 1_000_000 })
  const ran: string[] = []
  let isOpened = false
  on('command.register', () => ({ value: { command: 'runs' } }))
  on('session.start', (_, e) => ({ cwd: e.cwd }))
  on('ui.open', () => {
    isOpened = true
    return { value: { isPlaced: true } }
  })
  on('process.run', (_, e) => {
    const line = e.argv.join(' ')
    ran.push(line)
    const stdout = line.includes('ps --json')
      ? JSON.stringify({ project: 'widget', config_dir: '', runs: [run({ session: { id: 's1', config_dir: '', terminal: 'term_x' } })] })
      : line.includes('claude agents')
        ? JSON.stringify([{ pid: 30, sessionId: 's1', cwd: '/w/widget', kind: 'interactive', status: 'idle' }])
        : line.startsWith('orca') ? '{"ok":true}' : ''
    return { value: { exitCode: 0, stdout, stderr: '', isStdoutTruncated: false, isStderrTruncated: false } }
  })

  await $.session.start({ cwd: '/w/widget', surface: 'terminal', isInteractive: true })
  for (let i = 0; i < 50 && !isOpened; i++) await Promise.resolve()
  const ui = await $.ui.mount(PANE)
  await ui.press({ key: 'row-r1' })
  await ui.press({ key: 'go-r1' })
  expect(ran.filter(line => line.startsWith('orca'))).toEqual(['orca terminal switch --terminal term_x --json'])
  await ui.unmount()
})

test('a headless session starts nothing', async ($, on) => {
  let calls = 0
  on('session.start', (_, e) => ({ cwd: e.cwd }))
  on('process.run', () => {
    calls += 1
    return { value: { exitCode: 0, stdout: '', stderr: '', isStdoutTruncated: false, isStderrTruncated: false } }
  })
  await $.session.start({ cwd: '/w/widget', surface: null, isInteractive: false })
  expect(calls).toBe(0)
})
