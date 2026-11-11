// Second sign-in step for /admin/ (migration 20261112000100_admin_mfa.sql): the admin_* functions
// only run for a session that passed the 6-digit code of an authenticator app (aal2). An admin who
// signed in with the email code sees either the code form or, the first time, a QR code to add
// DramaRU to the authenticator. Everything is checked by Supabase Auth and the server; the page only
// asks for the code.
import { $, show, hide, rpc, sb } from './core.js';

function errorText(error) {
  const code = error?.code ?? error?.message;
  return ({
    mfa_verification_failed: 'Неверный код. Проверьте время на телефоне и введите новый код из приложения.',
    mfa_challenge_expired: 'Код устарел. Введите новый код из приложения.',
    mfa_totp_enroll_not_enabled: 'На сервере не включены коды из приложения (GOTRUE_MFA_TOTP_ENROLL_ENABLED, docs/admin-panel.md).',
    mfa_totp_verify_not_enabled: 'На сервере не включены коды из приложения (GOTRUE_MFA_TOTP_VERIFY_ENABLED, docs/admin-panel.md).',
    over_request_rate_limit: 'Слишком много попыток. Подождите несколько минут.',
    too_many_requests: 'Слишком много попыток. Подождите несколько минут.',
  })[code] ?? 'Не удалось проверить код. Проверьте соединение и попробуйте снова.';
}

const data = ({ data, error }) => {
  if (error) throw error;
  return data;
};

// Resolves 'ready' (the session may call admin_* functions), 'not_admin', or stays pending while the
// code form is on screen and resolves once the code is accepted.
export async function adminGate() {
  let session;
  try {
    session = await rpc('admin_session');
  } catch (error) {
    // a server without the migration does not ask for the second step yet
    if (error?.code === 'PGRST202') return 'ready';
    throw error;
  }
  if (!session?.admin) return 'not_admin';
  if (session.aal === 'aal2') return 'ready';

  const factors = data(await sb.auth.mfa.listFactors());
  const verified = (factors.totp ?? []).find((f) => f.status === 'verified');
  let factorId = verified?.id;
  if (!factorId) {
    // an earlier enrollment that was never confirmed would block a new one
    for (const f of factors.all ?? []) {
      if (f.factor_type === 'totp' && f.status !== 'verified') data(await sb.auth.mfa.unenroll({ factorId: f.id }));
    }
    const enrolled = data(await sb.auth.mfa.enroll({ factorType: 'totp', issuer: 'DramaRU', friendlyName: 'DramaRU admin' }));
    factorId = enrolled.id;
    $('#mfa-qr').src = enrolled.totp.qr_code;
    $('#mfa-secret').textContent = enrolled.totp.secret;
    $('#mfa-title').textContent = 'Защитите вход в админ-панель';
    $('#mfa-intro').textContent = 'Установите приложение-аутентификатор (Яндекс Ключ, Google Authenticator или другое), отсканируйте QR-код и введите 6 цифр из приложения. Дальше при каждом входе в админ-панель понадобится код из этого приложения.';
    show($('#mfa-enroll'));
  } else {
    $('#mfa-title').textContent = 'Код из приложения-аутентификатора';
    $('#mfa-intro').textContent = 'Откройте приложение-аутентификатор и введите 6 цифр для DramaRU.';
    hide($('#mfa-enroll'));
  }
  show($('#admin-mfa'));
  $('#mfa-code').focus?.();

  return new Promise((resolve) => {
    const form = $('#mfa-form');
    const button = $('#mfa-submit');
    form.addEventListener('submit', async (event) => {
      event.preventDefault();
      hide($('#mfa-error'));
      const code = $('#mfa-code').value.replace(/\s+/g, '');
      if (!/^\d{6}$/.test(code)) return show($('#mfa-error'), 'Введите 6 цифр из приложения.');
      button.disabled = true;
      try {
        data(await sb.auth.mfa.challengeAndVerify({ factorId, code }));
        hide($('#admin-mfa'));
        $('#mfa-code').value = '';
        resolve('ready');
      } catch (error) {
        show($('#mfa-error'), errorText(error));
        $('#mfa-code').value = '';
      } finally {
        button.disabled = false;
      }
    });
  });
}
