// ego lite 어댑터. scripts/test-accounts.py 가 앞에 `const INPUT = {...};` 를 붙여 `ego-browser nodejs` 의 표준입력으로 넘긴다.
// 이 파일에는 비밀값이 없다. 합친 스크립트는 디스크에 쓰지 않는다.
// 결과는 표시(MARK) 뒤의 JSON 한 줄뿐이고, 화면 글자·예외 문구는 내보내지 않는다.
const MARK = '[test-accounts] ';
const report = (result) => console.log(MARK + JSON.stringify(result));
const sleep = (ms) => new Promise((done) => setTimeout(done, ms));

// 화면 상태. 페이지 안에서 돌므로 바깥 변수를 쓰지 않는다.
const probe = (a) => {
  const visible = (el) => {
    const box = el.getBoundingClientRect();
    const style = getComputedStyle(el);
    return box.width > 0 && box.height > 0 && box.right > 0 && box.bottom > 0
      && style.visibility !== 'hidden' && style.display !== 'none';
  };
  const shown = (selector) => {
    try { return [...document.querySelectorAll(selector)].filter(visible); } catch { return []; }
  };
  const own = [...shown(a.username_selector), ...shown(a.password_selector)];
  const otp = /(^|[^a-z])(otp|totp|mfa|2fa)([^a-z]|$)|one[-_ ]?time|verification[-_ ]?code|auth[-_ ]?code/i;
  const mfa = shown('input').some((el) => !own.includes(el) && otp.test(`${el.name} ${el.id} ${el.autocomplete}`));
  const challenge = /recaptcha\/(api2|enterprise)\/(anchor|bframe)|hcaptcha\.com|challenges\.cloudflare\.com|arkoselabs\.com/;
  const captcha = shown('iframe').some((el) => challenge.test(el.src) && !/[?&]size=invisible/.test(el.src));
  let success = Boolean(a.success_selector || a.success_url);
  if (a.success_selector) success = shown(a.success_selector).length > 0;
  if (a.success_url) {
    const want = new URL(a.success_url);
    success = success && location.origin === want.origin && location.pathname === want.pathname
      && (!want.hash || location.hash === want.hash);
  }
  const form = shown(a.password_selector).length > 0;
  return { origin: location.origin, form, mfa, captcha, success: success && !form };
};

// origin 확인과 입력을 한 번의 페이지 실행에 묶는다. 그 사이에 다른 페이지로 넘어갈 수 없다.
const fill = (a) => {
  if (location.origin !== a.origin) return 'origin_mismatch';
  const first = (selector) => {
    try {
      return [...document.querySelectorAll(selector)].find((el) => el.getBoundingClientRect().width > 0);
    } catch { return undefined; }
  };
  const user = first(a.username_selector);
  const password = first(a.password_selector);
  if (!(user instanceof HTMLInputElement) || !(password instanceof HTMLInputElement) || password.type !== 'password') {
    return 'login_form_not_found';
  }
  const write = Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, 'value').set;
  for (const [el, text] of [[user, a.username], [password, a.password]]) {
    el.focus();
    write.call(el, '');
    el.dispatchEvent(new Event('input', { bubbles: true }));
    write.call(el, text);
    el.dispatchEvent(new Event('input', { bubbles: true }));
    el.dispatchEvent(new Event('change', { bubbles: true }));
  }
  return 'filled';
};

// 넣은 뒤의 길이만 비교한다. 값은 돌려주지 않는다.
const filledLengths = (a) => {
  const length = (selector) => [...document.querySelectorAll(selector)]
    .find((el) => el.getBoundingClientRect().width > 0)?.value.length;
  return location.origin === a.origin && length(a.username_selector) === a.username_length
    && length(a.password_selector) === a.password_length;
};

const clearPassword = (a) => {
  if (location.origin !== a.origin) return;
  const write = Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, 'value').set;
  for (const el of document.querySelectorAll(a.password_selector)) {
    if (!(el instanceof HTMLInputElement) || !el.value) continue;
    write.call(el, '');
    el.dispatchEvent(new Event('input', { bubbles: true }));
  }
};

// 페이지에 넘기는 값에서 비밀번호를 뺀다. fill 만 비밀번호를 받는다.
const { password: secret = '', ...PLAIN } = INPUT;

// 화면이 바뀌는 중에는 evaluate 가 실패할 수 있어 시간 안에서 다시 본다.
const waitFor = async (page, decide) => {
  const deadline = Date.now() + INPUT.wait_ms;
  for (;;) {
    let seen = null;
    try { seen = await page.evaluate(probe, PLAIN); } catch { await page.dismissDialog().catch(() => {}); }
    const result = seen && decide(seen);
    if (result) return result;
    if (Date.now() >= deadline) return { origin: seen?.origin };
    await sleep(200);
  }
};

const handoff = (seen) => {
  if (seen.captcha) return { status: 'handoff', reason: 'captcha_required', origin: seen.origin };
  if (seen.mfa) return { status: 'handoff', reason: 'mfa_required', origin: seen.origin };
  return null;
};

const open = async () => {
  const known = (await listTaskSpaces()).find((space) => space.name === INPUT.space);
  if (known) {
    // 사용자가 쥔 Space 는 건드리지 않는다. 우리 것이면 닫고 새로 연다.
    if (known.ownership === 'user' || known.ownership === 'agentDelegatedToUser') {
      return report({ status: 'failed', reason: 'browser_busy' });
    }
    await (await useTaskSpace(INPUT.space)).finish({ keep: [] });
  }
  const task = await createTaskSpace(INPUT.space);
  const page = task.page('p1');
  try { await page.goto(INPUT.login_url); } catch {
    await task.finish({ keep: [] });
    return report({ status: 'failed', reason: 'page_open_failed' });
  }
  const result = await waitFor(page, (seen) => handoff(seen)
    || (seen.origin !== INPUT.origin && { status: 'failed', reason: 'origin_mismatch', origin: seen.origin })
    || (seen.success && { status: 'failed', reason: 'already_logged_in', origin: seen.origin })
    || (seen.form && { status: 'ready', origin: seen.origin }));
  const final = result.status ? result : { status: 'failed', reason: 'login_form_not_found', ...result };
  if (final.status === 'handoff' && final.origin === INPUT.origin) await task.handOff();
  else if (final.status !== 'ready') await task.finish({ keep: [] });
  return report(final);
};

const submit = async () => {
  const task = await useTaskSpace(INPUT.space);
  const page = task.page('p1');
  let result = { status: 'failed', reason: 'browser_failed' };
  try {
    // 비밀번호를 페이지에 넘기기 전에 한 번, fill 안에서 입력 직전에 한 번 더 확인한다.
    const same = (await page.evaluate(() => location.origin)) === INPUT.origin;
    const filled = same ? await page.evaluate(fill, { ...PLAIN, password: secret }) : 'origin_mismatch';
    if (filled !== 'filled') {
      result = { status: 'failed', reason: filled };
    } else {
      await sleep(100); // 화면 코드가 값을 되돌리는 경우까지 본다
      const lengths = { ...PLAIN, username_length: INPUT.username.length, password_length: secret.length };
      if (!await page.evaluate(filledLengths, lengths)) {
        result = { status: 'failed', reason: 'fill_mismatch' };
      } else {
        result = { status: 'failed', reason: 'submit_failed' };
        const receipt = await page.click(INPUT.submit_selector, { label: 'submit login form' });
        if (receipt?.dialog) await page.dismissDialog();
        const seen = await waitFor(page, (now) => handoff(now) || (now.success && { status: 'success' }));
        result = seen.status ? seen : { status: 'failed', reason: 'login_rejected' };
      }
    }
  } catch { /* 예외 문구에 입력값이 섞일 수 있어 고정 코드만 남긴다 */ }
  await page.evaluate(clearPassword, PLAIN).catch(() => {});
  if (result.status === 'handoff') await task.handOff();
  else if (result.status === 'failed') await task.finish({ keep: [] });
  return report(result);
};

const close = async () => {
  await (await useTaskSpace(INPUT.space)).finish({ keep: [] });
  return report({ status: 'closed' });
};

try {
  await { open, submit, close }[INPUT.action]();
} catch {
  report({ status: 'failed', reason: 'browser_failed' });
}
