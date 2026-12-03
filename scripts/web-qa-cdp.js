#!/usr/bin/env node
// /web-qa 선택 CDP 어댑터(#726). Chromium 계열 브라우저가 CDP를 열어 두었고 사용자 브라우저 스킬이
// 페이지 안 스크립트 실행·네트워크 기록을 내주지 않을 때만 쓴다. 접속 주소는 설정으로만 받는다:
//   --cdp-url <주소> > 환경 변수 WEB_QA_CDP_URL > 설정(--config, 없으면 ./qa.config.json)의 browser.cdp_url
// 기본 주소·포트는 없다. 없으면 안내하고 exit 2.
// 수집한 요청·응답은 scripts/web-qa.py record로 넘긴다 — 가림·기록 규칙은 그 한 곳에만 있다.
//
//   tabs                                            열린 탭 목록
//   text  --tab <키|번호>                            화면 글자
//   goto  --tab <키> --url <주소> [--wait ms]          이동 후 글자 + 화면이 부른 API
//   click --tab <키> --target "<글자|css>" [--wait ms] 클릭 후 글자 + 화면이 부른 API
//   act   --tab <키> --js "<p·wait를 쓰는 async 본문>" [--wait ms] [--quiet]
//   api   --tab <키> --name <기록 이름> --method <M> --url <주소> [--body JSON] [--title T] [--noauth]
//   shot  --tab <키> --file <파일명> [--full]          휴대폰 번호·설정 실명을 가리고 <work>/media에 캡처
// 공통: --work <작업 폴더, 기본 .>, --config <설정>, --record <이름>(goto·click·act가 모은 API를 기록)
// 설정 키: tabs(키 → URL 일부), tokenCookies, tokenVars(키 → curl에 보일 변수명), apiPattern, noisePattern, redact.names
'use strict';
const fs = require('fs');
const os = require('os');
const path = require('path');
const { spawnSync } = require('child_process');

const WEB_QA = path.join(__dirname, 'web-qa.py');
const USAGE = 'usage: web-qa-cdp.js <tabs|text|goto|click|act|api|shot> [--cdp-url URL] [--work DIR] [--config FILE] [--tab KEY] ...';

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

const COMMANDS = ['tabs', 'text', 'goto', 'click', 'act', 'api', 'shot'];

function record(args, cfg, name, title, req, status, bodyText) {
  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'web-qa-'));
  try {
    const reqFile = path.join(tmp, 'req.json');
    const respFile = path.join(tmp, 'resp.txt');
    fs.writeFileSync(reqFile, JSON.stringify(req));
    fs.writeFileSync(respFile, bodyText || '');
    const argv = [WEB_QA, 'record', '--dir', args.work || '.', '--name', name, '--title', title || name,
      '--request', reqFile, '--status', String(status), '--response', respFile, '--token-var', req.tokenVar || 'TOKEN'];
    if (args.config) argv.push('--config', args.config);
    const r = spawnSync('python3', argv, { encoding: 'utf8' });
    if (r.status !== 0) process.stderr.write(r.stderr || 'web-qa.py record failed\n');
    else process.stdout.write(r.stdout);
  } finally {
    fs.rmSync(tmp, { recursive: true, force: true });
  }
}

async function main() {
  const args = parseArgs(process.argv.slice(2));
  const cmd = args._[0];
  if (!COMMANDS.includes(cmd)) usage(cmd ? '알 수 없는 명령: ' + cmd : '');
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
  if (pg) pg.on('response', async r => {
    const t = r.request().resourceType();
    if ((t !== 'xhr' && t !== 'fetch') || !apiRe.test(r.url()) || noiseRe.test(r.url())) return;
    let body = ''; try { body = await r.text(); } catch (e) { /* 본문 없는 응답 */ }
    log.push({ method: r.request().method(), url: r.url(), status: r.status(), body: r.request().postData() || '', resp: body });
  });
  const dump = () => {
    log.forEach(l => console.log(`\n[NET] ${l.method} ${l.status} ${l.url}${l.body ? '\n  REQ: ' + l.body.slice(0, 800) : ''}\n  RES: ${l.resp.slice(0, 1500)}`));
    if (args.record) log.forEach((l, i) => record(args, cfg, args.record, `${l.method} ${l.url}`,
      { method: l.method, url: l.url, headers: { Authorization: 'Bearer x' }, body: l.body || undefined, tokenVar }, l.status, l.resp));
  };
  const text = () => pg.evaluate(() => document.body.innerText);
  const waitMs = d => Number(args.wait || d);
  try {
    switch (cmd) {
      case 'tabs': pages().forEach((p, i) => console.log(i, p.url())); break;
      case 'text': console.log(await text()); break;
      case 'goto': await pg.goto(args.url); await wait(waitMs(3000)); console.log(await text()); dump(); break;
      case 'click': {
        const tg = args.target || '';
        const loc = /^[.#[]|^\w+[.#[]/.test(tg) ? pg.locator(tg) : pg.getByText(tg, { exact: false });
        await loc.first().click(); await wait(waitMs(2000));
        console.log('URL:', pg.url()); console.log(await text()); dump(); break;
      }
      case 'act': {
        const fn = new Function('p', 'wait', `return (async()=>{${args.js || ''}})()`);
        const r = await fn(pg, wait); await wait(waitMs(2000));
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
        console.log(`[${args.name}] ${args.method} ${args.url} -> ${r.s} (기록: web-qa.py record)`);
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
  await browser.close().catch(() => {});
}

main().then(() => process.exit(0), e => { process.stderr.write(String(e && e.stack || e) + '\n'); process.exit(1); });
