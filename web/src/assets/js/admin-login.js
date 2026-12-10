// Sign-in for /admin/: username + password (migration 20261210000300_admin_password_login.sql).
// A username maps to an internal Auth address <username>@admin.dramaru.com that never receives
// mail; deploy/scripts/admin-user.sh creates it with a password and adds it to admin_users.
// Supabase Auth checks the password and the server (is_admin()) decides who is an admin; the page
// only asks for the two fields.
import { $, show, hide, rpc, sb } from './core.js';

export const ADMIN_EMAIL_DOMAIN = 'admin.dramaru.com';
const USERNAME = /^[a-z0-9][a-z0-9._-]{1,31}$/;

// «admin» → admin@admin.dramaru.com; a full address (an older email admin with a password) as is.
export function adminEmail(login) {
  const value = String(login ?? '').trim().toLowerCase();
  if (value.includes('@')) return /^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(value) ? value : null;
  return USERNAME.test(value) ? `${value}@${ADMIN_EMAIL_DOMAIN}` : null;
}

function errorText(error) {
  const code = error?.code ?? error?.message;
  return ({
    invalid_credentials: 'Неверный логин или пароль.',
    'Invalid login credentials': 'Неверный логин или пароль.',
    user_banned: 'Этот аккаунт заблокирован.',
    over_request_rate_limit: 'Слишком много попыток. Подождите несколько минут.',
    too_many_requests: 'Слишком много попыток. Подождите несколько минут.',
    NOT_ADMIN: 'Этот аккаунт не администратор.',
  })[code] ?? 'Не удалось войти. Проверьте соединение и попробуйте снова.';
}

// Whether the signed-in account is an admin. A server without admin_session lets the
// admin_* calls decide.
export async function isAdminSession() {
  try {
    return Boolean((await rpc('admin_session'))?.admin);
  } catch (error) {
    if (error?.code === 'PGRST202') return true;
    throw error;
  }
}

// Shows the form (with an optional reason) and resolves once an admin account has signed in.
export function adminLogin(reason) {
  $('#login-intro').textContent = reason ?? 'Введите логин и пароль администратора.';
  hide($('#login-error'));
  show($('#admin-login'));
  $('#login-username').focus?.();

  return new Promise((resolve) => {
    const form = $('#login-form');
    const button = $('#login-submit');
    const onSubmit = async (event) => {
      event.preventDefault();
      hide($('#login-error'));
      const email = adminEmail($('#login-username').value);
      const password = $('#login-password').value;
      if (!email) return show($('#login-error'), 'Введите логин: латинские буквы, цифры, точка, дефис или подчёркивание.');
      if (!password) return show($('#login-error'), 'Введите пароль.');
      button.disabled = true;
      try {
        const { error } = await sb.auth.signInWithPassword({ email, password });
        if (error) throw error;
        if (!await isAdminSession()) {
          await sb.auth.signOut();
          throw new Error('NOT_ADMIN');
        }
        $('#login-password').value = '';
        hide($('#admin-login'));
        form.removeEventListener('submit', onSubmit);
        resolve();
      } catch (error) {
        show($('#login-error'), errorText(error));
        $('#login-password').value = '';
      } finally {
        button.disabled = false;
      }
    };
    form.addEventListener('submit', onSubmit);
  });
}
