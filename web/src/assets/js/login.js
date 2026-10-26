// Login by e-mail + one-time code (the same account as in the app): signInWithOtp creates the
// account on first login, verifyOtp('email') signs in. No password is ever set on the site.

import {
  $, authErrorText, cfg, hide, initHeader, recordConsent, safeNext, sb, sessionUser, show,
} from './core.js';

const params = new URLSearchParams(location.search);
const requestedNext = safeNext(params.get('next'));
// never back to the login page itself (a signed-in visitor would bounce forever)
const next = requestedNext.startsWith('/login') ? '/account/' : requestedNext;

const emailForm = $('#email-form');
const emailInput = $('#email');
const consent = $('#consent');
const marketing = $('#marketing');
const emailError = $('#email-error');
const sendBtn = $('#send-btn');
const codeForm = $('#code-form');
const codeInput = $('#code');
const codeError = $('#code-error');
const verifyBtn = $('#verify-btn');
const resendBtn = $('#resend-btn');
const resendTimer = $('#resend-timer');

let email = null;
let timer = null;

// deliberately simple: the server validates too, and the code only reaches a mailbox the user owns
const EMAIL = /^[^\s@]+@[^\s@.]+(\.[^\s@.]+)+$/;

function normalizeEmail(value) {
  const address = value.trim().toLowerCase();
  return address.length <= 254 && EMAIL.test(address) ? address : null;
}

async function requestCode() {
  const { error } = await sb.auth.signInWithOtp({ email, options: { shouldCreateUser: true } });
  if (error) throw error;
}

function startResendTimer() {
  clearInterval(timer);
  let left = cfg.RESEND_SECONDS;
  hide(resendBtn);
  const tick = () => {
    if (left <= 0) {
      clearInterval(timer);
      resendTimer.textContent = '';
      show(resendBtn);
      return;
    }
    const m = Math.floor(left / 60);
    const s = String(left % 60).padStart(2, '0');
    resendTimer.textContent = `Отправить код ещё раз можно через ${m}:${s}`;
    left -= 1;
  };
  tick();
  timer = setInterval(tick, 1000);
}

function showCodeStep() {
  hide($('#step-email'));
  show($('#step-code'));
  $('#email-display').textContent = email;
  codeInput.value = '';
  hide(codeError);
  codeInput.focus();
  startResendTimer();
}

// Consent goes to the server-side log (record_consent: type, text version, time, IP), and a copy into
// the account's metadata. An unticked marketing box is not a withdrawal of an earlier "yes", so only a
// "yes" is written.
async function rememberConsent() {
  const version = cfg.LEGAL_VERSIONS.consent;
  await recordConsent('pd_processing', version);
  if (marketing.checked) await recordConsent('marketing', version);
  const record = { at: new Date().toISOString(), version, source: 'web' };
  const data = { pd_consent: record };
  if (marketing.checked) data.marketing_consent = record;
  await sb.auth.updateUser({ data }).catch(() => {});
}

emailInput.addEventListener('input', () => hide(emailError));

emailForm.addEventListener('submit', async (event) => {
  event.preventDefault();
  hide(emailError);
  email = normalizeEmail(emailInput.value);
  if (!email) {
    show(emailError, 'Проверьте адрес электронной почты, например name@example.ru.');
    emailInput.focus();
    return;
  }
  if (!consent.checked) {
    show(emailError, 'Чтобы продолжить, дайте согласие на обработку персональных данных.');
    consent.focus();
    return;
  }
  sendBtn.disabled = true;
  sendBtn.textContent = 'Отправляем код…';
  try {
    await requestCode();
    showCodeStep();
  } catch (error) {
    show(emailError, authErrorText(error));
  } finally {
    sendBtn.disabled = false;
    sendBtn.textContent = 'Получить код';
  }
});

codeInput.addEventListener('input', () => {
  codeInput.value = codeInput.value.replace(/\D/g, '').slice(0, cfg.OTP_LENGTH);
  hide(codeError);
  if (codeInput.value.length === cfg.OTP_LENGTH) codeForm.requestSubmit();
});

let verifying = false;
codeForm.addEventListener('submit', async (event) => {
  event.preventDefault();
  if (verifying) return;
  const token = codeInput.value;
  if (token.length !== cfg.OTP_LENGTH) {
    show(codeError, `Код состоит из ${cfg.OTP_LENGTH} цифр.`);
    return;
  }
  verifying = true;
  verifyBtn.disabled = true;
  verifyBtn.textContent = 'Проверяем…';
  try {
    const { error } = await sb.auth.verifyOtp({ email, token, type: 'email' });
    if (error) throw error;
    await rememberConsent();
    location.replace(next);
  } catch (error) {
    show(codeError, authErrorText(error));
    codeInput.select();
    verifying = false;
    verifyBtn.disabled = false;
    verifyBtn.textContent = 'Войти';
  }
});

resendBtn.addEventListener('click', async () => {
  hide(codeError);
  resendBtn.disabled = true;
  try {
    await requestCode();
    startResendTimer();
  } catch (error) {
    show(codeError, authErrorText(error));
  } finally {
    resendBtn.disabled = false;
  }
});

$('#change-email').addEventListener('click', () => {
  clearInterval(timer);
  hide($('#step-code'));
  show($('#step-email'));
  emailInput.focus();
});

const apiHost = new URL(cfg.SUPABASE_URL).hostname;
if (['127.0.0.1', 'localhost'].includes(apiHost)) show($('#dev-hint'));

// already signed in: nothing to do here
if (await sessionUser()) location.replace(next);
initHeader();
