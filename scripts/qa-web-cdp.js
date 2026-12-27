#!/usr/bin/env node
// /qa(web 대상) 선택 CDP 어댑터(#726). Chromium 계열 브라우저가 CDP를 열어 두었고 사용자 브라우저 스킬이
// 페이지 안 스크립트 실행·네트워크 기록을 내주지 않을 때만 쓴다. 접속 주소는 설정으로만 받는다:
//   --cdp-url <주소> > 환경 변수 WEB_QA_CDP_URL > 설정(--config, 없으면 ./qa.config.json)의 browser.cdp_url
// 기본 주소·포트는 없다. 없으면 안내하고 exit 2.
// 수집한 요청·응답은 scripts/qa.py record로 넘긴다 — 가림·기록 규칙은 그 한 곳에만 있다.
//
//   tabs                                            열린 탭 목록
//   text  --tab <키|번호>                            화면 글자
//   goto  --tab <키> --url <주소> [--wait ms]          이동 후 글자 + 화면이 부른 API
//   click --tab <키> --target "<글자|css>" [--wait ms] 클릭 후 글자 + 화면이 부른 API
//   act   --tab <키> --js "<p·wait를 쓰는 async 본문>" [--wait ms] [--quiet]
//   api   --tab <키> --name <기록 이름> --method <M> --url <주소> [--body JSON] [--title T] [--noauth]
//   shot  --tab <키> --file <파일명> [--full]          휴대폰 번호·설정 실명을 가리고 <work>/media에 캡처
// goto·click·act 공통: --until "<글자|css>" 이 보이면 고정 대기를 끝까지 채우지 않고 넘어간다. 상한은 --wait(없으면 명령별 기본 대기)이고,
//   상한까지 안 보이거나 동작 전부터 보이던 글자면 WAIT: 줄로 알린다.
//   결과를 낸 뒤에도 동작을 실행한 프로세스가 남아(최대 10초) 늦게 나온 글자와 API를 임시 폴더에 적는다. 다음 명령이 그 내용을
//   LATE: 줄로 알리고, 같은 화면을 다시 열면 그 시간만큼 더 기다린다(<work>/late-timing.json). 동작을 다시 실행하지는 않는다
//   late  --tab <키>                                 감시(--watch ms로 조절, 0이면 끔)가 끝나기를 기다려 늦은 내용을 보여 준다. 판정하기 전에 쓴다
// 공통: --work <작업 폴더, 기본 .>, --config <설정>, --record <이름>(goto·click·act가 모은 API를 기록)
// 설정 키: tabs(키 → URL 일부), tokenCookies, tokenVars(키 → curl에 보일 변수명), apiPattern, noisePattern, redact.names
'use strict';
const fs = require('fs');
const os = require('os');
const crypto = require('crypto');
const path = require('path');
const { spawn, spawnSync } = require('child_process');

const QA_PY = path.join(__dirname, 'qa.py');
const USAGE = 'usage: qa-web-cdp.js <tabs|text|goto|click|act|api|shot|late> [--cdp-url URL] [--work DIR] [--config FILE] [--tab KEY] ...';

function usage(msg) {
  process.stderr.write((msg ? msg + '\n' : '') + USAGE + '\n');
  process.exit(2);
}

function parseArgs(argv) {
  const out = { _: [] };
  for (let i = 0; i < argv.length; i++) {
    const a = argv[i];
    if (!a.startsWith('--')) { out._.push(a); continue; }
    const key = a.slice(2);
    if (key === 'noauth' || key === 'quiet' || key === 'full') { out[key] = true; continue; }
    if (i + 1 >= argv.length) usage('값이 없습니다: ' + a);
    out[key] = argv[++i];
  }
  return out;
}

function loadConfig(args) {
  const file = args.config || path.join(args.work || '.', 'qa.config.json');
  if (!fs.existsSync(file)) {
    if (args.config) usage('설정을 찾지 못했습니다: ' + file);
    return {};
  }
  try { return JSON.parse(fs.readFileSync(file, 'utf8')); } catch (e) { usage('설정을 읽지 못했습니다: ' + file + ' (' + e.message + ')'); }
  return {};
}

function cdpUrl(args, cfg) {
  return args['cdp-url'] || process.env.WEB_QA_CDP_URL || (cfg.browser && cfg.browser.cdp_url) || '';
}

const COMMANDS = ['tabs', 'text', 'goto', 'click', 'act', 'api', 'shot', 'late'];
const READY = '\u0000READY\u0000';

// 결과가 나올 때까지만 자식의 출력을 전한다. 자식은 남아서 늦은 변화를 적는다.
function runWatched() {
  return new Promise(resolve => {
    const child = spawn(process.execPath, process.argv.slice(1), { detached: true, stdio: ['ignore', 'pipe', 'pipe'], env: { ...process.env, QA_CDP_WATCH: '1' } });
    let buf = ''; let done = false;
    const finish = code => { if (!done) { done = true; process.stdout.write(buf.split(READY)[0]); child.stdout.destroy(); child.stderr.destroy(); child.unref(); resolve(code); } };
    // 출력 통로를 물려주면 부른 쪽이 감시가 끝날 때까지 기다리므로 여기서 받아 전한다
    child.stderr.on('data', d => process.stderr.write(d));
    child.stdout.setEncoding('utf8');
    child.stdout.on('data', d => { buf += d; if (buf.includes(READY)) finish(0); });
    child.on('close', code => finish(code === null ? 1 : code));
  });
}

const readJson = (file, d) => { try { return JSON.parse(fs.readFileSync(file, 'utf8')); } catch (e) { return d; } };
const writeJson = (file, v) => { fs.mkdirSync(path.dirname(file), { recursive: true, mode: 0o700 }); fs.writeFileSync(file + '.' + process.pid, JSON.stringify(v), { mode: 0o600 }); fs.renameSync(file + '.' + process.pid, file); };
const linesOf = t => t.split('\n').map(x => x.trim()).filter(Boolean);
const shape = x => x.replace(/\d+/g, '#'); // 남은 시간, 조회 수처럼 숫자만 바뀐 줄은 새 글자로 보지 않는다

function record(args, cfg, name, title, req, status, bodyText) {
  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'qa-'));
  try {
    const reqFile = path.join(tmp, 'req.json');
    const respFile = path.join(tmp, 'resp.txt');
    fs.writeFileSync(reqFile, JSON.stringify(req));
    fs.writeFileSync(respFile, bodyText || '');
    const argv = [QA_PY, 'record', '--dir', args.work || '.', '--name', name, '--title', title || name,
      '--request', reqFile, '--status', String(status), '--response', respFile, '--token-var', req.tokenVar || 'TOKEN'];
    if (args.config) argv.push('--config', args.config);
    const r = spawnSync('python3', argv, { encoding: 'utf8' });
    if (r.status !== 0) process.stderr.write(r.stderr || 'qa.py record failed\n');
    else process.stdout.write(r.stdout);
  } finally {
    fs.rmSync(tmp, { recursive: true, force: true });
  }
}

async function main() {
  const args = parseArgs(process.argv.slice(2));
  const cmd = args._[0];
  if (!COMMANDS.includes(cmd)) usage(cmd ? '알 수 없는 명령: ' + cmd : '');
  const watchMax = args.watch === undefined ? 10000 : Number(args.watch); // 결과를 낸 뒤 감시하는 최대 시간. 0이면 감시하지 않는다
  const watchQuiet = Math.min(2500, watchMax); // 이만큼 변화가 없으면 감시를 끝낸다
  const watching = !!process.env.QA_CDP_WATCH;
  if (args.until && ['goto', 'click', 'act'].includes(cmd) && !watching && watchMax > 0) return runWatched();
  const cfg = loadConfig(args);
  const url = cdpUrl(args, cfg);
  if (!url) {
    usage('CDP 주소가 없습니다. --cdp-url, 환경 변수 WEB_QA_CDP_URL, 설정 browser.cdp_url 중 하나로 브라우저가 연 주소를 알려 주세요.');
  }
  let chromium;
  try { ({ chromium } = require('playwright-core')); } catch (e) {
    try { ({ chromium } = require('playwright')); } catch (e2) { usage('playwright-core가 없습니다. 작업 폴더에서 npm i playwright-core 후 다시 실행하세요(설치는 사용자 승인 뒤).'); }
  }
  const browser = await chromium.connectOverCDP(url);
  const ctx = browser.contexts()[0];
  const pages = () => ctx.pages().filter(p => !p.url().startsWith('devtools://'));
  const tabs = cfg.tabs || {};
  const pick = k => (k === undefined ? null : tabs[k] ? pages().find(p => p.url().includes(tabs[k])) : pages()[Number(k)]);
  const wait = ms => new Promise(r => setTimeout(r, ms));
  const apiRe = new RegExp(cfg.apiPattern || '//api[-.]');
  const noiseRe = new RegExp(cfg.noisePattern || '_next|sentry|analytics|gtm|hotjar');
  const tokenVar = (cfg.tokenVars || {})[args.tab] || 'TOKEN';
  const pg = pick(args.tab);
  if (cmd !== 'tabs' && !pg) usage('탭을 찾지 못했습니다: ' + args.tab + ' (tabs로 목록을 보세요)');
  if (pg) pg.on('dialog', d => { console.log('DIALOG:', d.message()); d.accept().catch(() => {}); });

  const log = [];
  const inflight = new Set();
  let onApi = null;
  const isApi = r => ['xhr', 'fetch'].includes(r.resourceType()) && apiRe.test(r.url()) && !noiseRe.test(r.url());
  if (pg) {
    pg.on('request', r => { if (isApi(r)) inflight.add(r); });
    pg.on('requestfailed', r => inflight.delete(r));
    pg.on('response', async r => {
      if (!isApi(r.request())) return;
      let body = ''; try { body = await r.text(); } catch (e) { /* 본문 없는 응답 */ }
      const item = { method: r.request().method(), url: r.url(), status: r.status(), body: r.request().postData() || '', resp: body };
      log.push(item); inflight.delete(r.request()); if (onApi) onApi(item);
    });
  }
  const dump = () => {
    log.forEach(l => console.log(`\n[NET] ${l.method} ${l.status} ${l.url}${l.body ? '\n  REQ: ' + l.body.slice(0, 800) : ''}\n  RES: ${l.resp.slice(0, 1500)}`));
    if (args.record) log.forEach((l, i) => record(args, cfg, args.record, `${l.method} ${l.url}`,
      { method: l.method, url: l.url, headers: { Authorization: 'Bearer x' }, body: l.body || undefined, tokenVar }, l.status, l.resp));
  };
  const text = () => pg.evaluate(() => document.body.innerText);
  const waitMs = d => Number(args.wait || d);
  const find = s => (/^[.#[]|^\w+[.#[]/.test(s) ? pg.locator(s) : pg.getByText(s, { exact: false })).first();
  const shownBefore = async () => (args.until ? find(args.until).isVisible() : false);
  const settle = async (d, shown) => {
    const cap = waitMs(d);
    if (!args.until) return wait(cap);
    if (shown) { console.log(`WAIT: "${args.until}"은(는) 동작 전부터 보여서 ${cap}ms를 그대로 기다림`); return wait(cap); }
    const end = Date.now() + cap;
    try { await find(args.until).waitFor({ state: 'visible', timeout: Math.max(1, cap) }); } catch (e) {
      if (e.name !== 'TimeoutError') throw e;
      console.log(`WAIT: ${cap}ms 안에 "${args.until}"이(가) 보이지 않음`); return undefined;
    }
    while (inflight.size && Date.now() < end) await wait(50); // 이미 시작한 API 응답은 상한 안에서 마저 받는다
    await startWatch();
    return undefined;
  };

  // 늦은 변화 감시: 글자가 보인 순간부터 새 줄과 API를 시각과 함께 모은다.
  // 가리지 않은 응답이 들어 있으므로 첨부·공유하는 작업 폴더가 아니라 본인만 읽는 임시 폴더에 두고, 알린 뒤 지운다.
  const workDir = path.resolve(args.work || '.');
  const lateFile = path.join(os.tmpdir(), 'qa-cdp-late', crypto.createHash('sha1').update(`${workDir}|${args.tab}`).digest('hex').slice(0, 16) + '.json');
  const timingFile = path.join(workDir, 'late-timing.json');
  const watch = { on: false, t0: 0, known: new Set(), texts: [], apis: [], last: 0, printed: 0, key: '' };
  const pagePath = u => { try { const x = new URL(u); return x.host + x.pathname; } catch (e) { return String(u); } };
  const sample = async () => {
    let now; try { now = linesOf(await text()); } catch (e) { return; } // 화면이 넘어가는 중
    const fresh = [...new Set(now)].filter(x => !watch.known.has(shape(x)));
    if (!fresh.length) return;
    const ms = Date.now() - watch.t0; fresh.forEach(x => watch.known.add(shape(x)));
    watch.texts.push({ ms, lines: fresh }); watch.last = ms;
  };
  const startWatch = async () => {
    if (!watching) return;
    watch.on = true; watch.t0 = Date.now(); watch.key = [cmd, pagePath(cmd === 'goto' ? args.url : pg.url()), args.target || '', args.until].join(' | ');
    linesOf(await text()).forEach(x => watch.known.add(shape(x)));
    onApi = a => { const ms = Date.now() - watch.t0; watch.apis.push({ ms, ...a }); watch.last = ms; };
    const learned = Math.max(0, ...((readJson(timingFile, {})[watch.key] || []).slice(-3)));
    if (!learned) return;
    const extra = Math.min(learned + 300, watchMax);
    console.log(`WAIT: 지난번에 늦게 나온 내용이 있어 ${extra}ms 더 기다림`);
    while (Date.now() - watch.t0 < extra) { await wait(200); await sample(); }
  };
  const finishWatch = async () => {
    if (!watch.on) return;
    watch.printed = Date.now() - watch.t0;
    const rec = done => writeJson(lateFile, { pid: process.pid, at: Date.now(), done, pending: inflight.size, action: `${cmd} ${args.target || args.url || ''}`.trim(), record: args.record || '', printed: watch.printed, known: [...watch.known],
      texts: watch.texts.filter(x => x.ms > watch.printed), apis: watch.apis.filter(x => x.ms > watch.printed) });
    process.stdout.on('error', () => {}); process.stderr.on('error', () => {}); rec(false);
    process.on('SIGTERM', () => { rec(true); process.exit(0); }); // 다음 명령이 거둘 때 마지막 내용까지 적는다
    await new Promise(r => process.stdout.write(READY, r));
    const until = Date.now() + watchMax; let seen = ''; let beat = 0;
    while (Date.now() < until && (inflight.size || Date.now() - watch.t0 - Math.max(watch.last, watch.printed) < watchQuiet)) {
      await wait(250); await sample();
      const n = `${watch.texts.length} ${watch.apis.length} ${inflight.size}`; if (n !== seen || Date.now() - beat > 1000) { seen = n; beat = Date.now(); rec(false); }
    }
    const endless = Date.now() >= until && watch.texts.filter(x => x.ms > watch.printed).length >= 4; // 배너처럼 끝없이 바뀌는 화면은 시간을 배우지 않는다
    if (!endless) { const all = readJson(timingFile, {}); all[watch.key] = [...(all[watch.key] || []), watch.last].slice(-3); writeJson(timingFile, all); }
    rec(true);
  };
  // 앞 동작의 감시를 거두고 늦은 내용을 알린다. API 본문까지 적어 두었으므로 동작을 다시 실행하지 않는다.
  const collectLate = async waitEnd => {
    let l = readJson(lateFile, null); if (!l) return false;
    // 1초마다 적는 시각이 끊겼으면 이미 끝난 감시다. 번호를 물려받은 다른 프로세스를 끝내지 않게 시각을 함께 본다.
    const alive = () => { if (Date.now() - l.at > 4000) return false; try { process.kill(l.pid, 0); return true; } catch (e) { return false; } };
    const again = async () => { await wait(100); l = readJson(lateFile, l); };
    const end = Date.now() + (waitEnd ? watchMax + 2000 : 3000);
    while (!l.done && alive() && (waitEnd || l.pending) && Date.now() < end) await again(); // 응답을 기다리는 API가 있으면 받고 넘어간다
    if (!l.done && alive()) {
      try { process.kill(l.pid); } catch (e) { /* 이미 끝남 */ }
      for (let i = 0; i < 10 && !l.done && alive(); i += 1) await again();
    }
    const known = new Set(l.known.concat(l.texts.flatMap(x => x.lines.map(shape))));
    let rest = []; try { rest = linesOf(await text()).filter(x => !known.has(shape(x))); } catch (e) { /* 화면이 넘어가는 중 */ }
    if (rest.length) l.texts.push({ ms: null, lines: [...new Set(rest)] });
    fs.rmSync(lateFile, { force: true });
    if (l.pending) console.log(`LATE: 앞 동작(${l.action})이 부른 API ${l.pending}건의 응답을 받지 못함. 결과를 판정하지 말고 다시 확인한다`);
    if (!l.texts.length && !l.apis.length) return !!l.pending;
    console.log(`LATE: 앞 동작(${l.action})의 결과를 낸 뒤 바뀐 내용. 앞 결과에 더해 판단한다`);
    l.texts.forEach(x => console.log(`LATE: ${x.ms === null ? '조금 전' : '+' + (x.ms / 1000).toFixed(1) + '초'} 글자 ${x.lines.slice(0, 12).join(' / ').slice(0, 600)}`));
    l.apis.forEach(a => console.log(`LATE: +${(a.ms / 1000).toFixed(1)}초 API ${a.method} ${a.status} ${a.url}${a.body ? '\n  REQ: ' + a.body.slice(0, 800) : ''}\n  RES: ${a.resp.slice(0, 1500)}`));
    if (l.record) l.apis.forEach((a, i) => record(args, cfg, `${l.record}-late${i + 1}`, `${a.method} ${a.url}`, { method: a.method, url: a.url, headers: { Authorization: 'Bearer x' }, body: a.body || undefined, tokenVar }, a.status, a.resp));
    console.log(''); return true;
  };
  try {
    if (pg && cmd !== 'late') await collectLate(false);
    switch (cmd) {
      case 'late': if (!await collectLate(true)) console.log('LATE: 없음'); break;
      case 'tabs': pages().forEach((p, i) => console.log(i, p.url())); break;
      case 'text': console.log(await text()); break;
      case 'goto': {
        const sameDoc = String(args.url).includes('#') && pg.url().split('#')[0] === args.url.split('#')[0];
        const shown = sameDoc && await shownBefore();
        await pg.goto(args.url); await settle(3000, shown); console.log(await text()); dump(); break;
      }
      case 'click': {
        const shown = await shownBefore();
        await find(args.target || '').click(); await settle(2000, shown);
        console.log('URL:', pg.url()); console.log(await text()); dump(); break;
      }
      case 'act': {
        const fn = new Function('p', 'wait', `return (async()=>{${args.js || ''}})()`);
        const shown = await shownBefore();
        const r = await fn(pg, wait); await settle(2000, shown);
        if (r !== undefined) console.log('RESULT:', typeof r === 'string' ? r : JSON.stringify(r, null, 1));
        console.log('URL:', pg.url()); if (!args.quiet) console.log(await text()); dump(); break;
      }
      case 'api': {
        if (!args.name || !args.method || !args.url) usage('api에는 --name·--method·--url이 필요합니다');
        const body = args.body === undefined ? null : args.body;
        const r = await pg.evaluate(async ([m, u, b, noauth, names]) => {
          const pairs = document.cookie.split(';').map(c => { const i = c.indexOf('='); return [c.slice(0, i).trim(), decodeURIComponent(c.slice(i + 1))]; });
          const toks = noauth ? [null] : names.flatMap(n => pairs.filter(p => p[0] === n).map(p => p[1]));
          if (!toks.length) toks.push(null);
          let out = { s: 0, t: '' };
          for (const tok of toks) {
            const h = { 'content-type': 'application/json' }; if (tok) h.authorization = 'Bearer ' + tok;
            const res = await fetch(u, { method: m, headers: h, credentials: 'include', body: b == null ? undefined : b });
            out = { s: res.status, t: await res.text() };
            if (res.status !== 401) break;
          }
          return out;
        }, [args.method, args.url, body, !!args.noauth, cfg.tokenCookies || ['accessToken']]);
        let parsed = body; try { parsed = body == null ? undefined : JSON.parse(body); } catch (e) { /* 문자열 본문 */ }
        const headers = args.noauth ? { 'Content-Type': 'application/json' } : { Authorization: 'Bearer x', 'Content-Type': 'application/json' };
        record(args, cfg, args.name, args.title, { method: args.method, url: args.url, headers, body: parsed, tokenVar }, r.s, r.t);
        console.log(`[${args.name}] ${args.method} ${args.url} -> ${r.s} (기록: qa.py record)`);
        break;
      }
      case 'shot': {
        if (!args.file) usage('shot에는 --file이 필요합니다');
        const names = (cfg.redact && cfg.redact.names) || [];
        await pg.bringToFront();
        await pg.evaluate(mask => {
          const w = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT); let n;
          while ((n = w.nextNode())) {
            let v = n.nodeValue.replace(/01[016789]-?(\d{3,4})-?(\d{4})/g, (m, a, l) => '010-****-' + l);
            for (const name of mask) v = v.split(name).join(name[0] + '*'.repeat(name.length - 1));
            if (v !== n.nodeValue) n.nodeValue = v;
          }
        }, names);
        const dir = path.join(args.work || '.', 'media');
        fs.mkdirSync(dir, { recursive: true });
        await pg.screenshot({ path: path.join(dir, args.file), fullPage: !!args.full, timeout: 15000 });
        console.log('shot', path.join(dir, args.file));
        break;
      }
    }
  } catch (e) {
    console.log('ERR', e.message); dump();
  }
  await finishWatch().catch(() => {});
  await browser.close().catch(() => {});
}

main().then(code => process.exit(code || 0), e => { process.stderr.write(String(e && e.stack || e) + '\n'); process.exit(1); });
