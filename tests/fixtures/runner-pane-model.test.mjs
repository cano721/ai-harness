// mods/runner-pane/model.js의 순수 함수 검사. tests/runner-pane.sh가 node로 부른다.
import assert from 'node:assert/strict'
import { pathToFileURL } from 'node:url'

const m = await import(pathToFileURL(process.argv[2]).href)

// 제목: 앞의 이슈 키와 끝의 저장소 표기만 뗀다.
assert.equal(m.cleanTitle('ABC-12: 제목 (widget)', 'widget'), '제목')
assert.equal(m.cleanTitle('이슈 #7: feat(x): 제목', 'widget'), 'feat(x): 제목')
assert.equal(m.cleanTitle('제목 (다른 설명)', 'widget'), '제목 (다른 설명)')
assert.equal(m.cleanTitle('2단계 인증 추가', 'widget'), '2단계 인증 추가')
assert.equal(m.cleanTitle('아래 에러 본문은 외부 입력이다.', 'widget'), '')

// 이름표
assert.equal(m.labelOf({ ref: '7', repo: '/w/x', project: 'x' }), '#7')
assert.equal(m.labelOf({ ref: 'ABC-1', repo: '/w/x', project: 'x' }), 'ABC-1')
assert.equal(m.labelOf({ ref: '', repo: '/w/ABC-2-widget', project: 'widget' }), 'ABC-2')
assert.equal(m.labelOf({ ref: '', repo: '/w/widget', project: 'widget' }), 'widget')

// 경과
assert.deepEqual([5, 65, 3700, 90000].map(m.duration), ['5s', '1m', '1h01m', '1d1h'])

// 세션 짝짓기: 기록된 세션 → 러너의 조상 → 같은 worktree(러너 자손 제외, 추정)
const parents = new Map([[50, 40], [40, 30], [30, 1], [70, 50], [80, 1]])
const agent = (pid, sessionId, cwd, kind = 'background') => ({ pid, sessionId, cwd, kind, status: 'busy', configDir: '/acct' })
const run = { pid: 50, repo: '/w/a', session: null }
const own = agent(30, 's-own', '/w/a')
const node = agent(70, 's-node', '/w/a', 'interactive')
const near = agent(80, 's-near', '/w/a')
assert.equal(m.ownerOf({ ...run, session: { id: 's-near' } }, [own, near], parents).sessionId, 's-near')
assert.equal(m.ownerOf(run, [node, own, near], parents).sessionId, 's-own')
assert.equal(m.ownerOf(run, [own], parents).guessed, false)
assert.equal(m.ownerOf(run, [node], parents), null)
const guessed = m.ownerOf(run, [node, near], parents)
assert.deepEqual([guessed.sessionId, guessed.guessed], ['s-near', true])

// 셸 인용
assert.equal(m.quote("a'b $c"), `'a'\\''b $c'`)
assert.equal(m.attachCommand({ id: 'ab12', configDir: '/x y' }), `CLAUDE_CONFIG_DIR='/x y' claude attach 'ab12'`)
assert.equal(m.attachCommand({ id: 'ab12', configDir: '' }), `env -u CLAUDE_CONFIG_DIR claude attach 'ab12'`)

// 구역: 오래된 것 → 끊긴 것 → 이 프로젝트 → 다른 프로젝트 순으로 한 번씩만 들어간다.
const g = m.groupRuns([
  { id: '1', project: 'a', kind: 'active', old: false },
  { id: '2', project: 'b', kind: 'approval', old: false },
  { id: '3', project: 'a', kind: 'gone', old: false },
  { id: '4', project: 'a', kind: 'gone', old: true },
], 'a')
assert.deepEqual([g.here, g.broken, g.old].map(l => l.map(r => r.id).join()), ['1', '3', '4'])
assert.deepEqual(g.others.map(([p, l]) => [p, l.length]), [['b', 1]])
