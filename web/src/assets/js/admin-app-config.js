// «Приложение»: offered / required update per platform and maintenance for the iOS and Android
// apps (app_settings, read by get_app_config in the apps). The server checks is_admin() and
// refuses a required build above the latest one.
import { $, show, hide, rpc } from './core.js';

const platforms = { ios: 'iPhone', android: 'Android' };
let current = null;
const field = (form, name) => form.querySelector(`[name="${name}"]`);

function errorText(error) {
  return ({
    FORBIDDEN: 'Нет доступа: этот аккаунт не администратор.',
    BAD_BUILD: 'Номер сборки — целое число от 0 до 1000000.',
    BAD_PLATFORM: 'Неизвестная платформа.',
    MIN_ABOVE_LATEST: 'Обязательная сборка не может быть больше новой.',
    MESSAGE_TOO_LONG: 'Сообщение длиннее 500 символов.',
  })[error?.message] ?? 'Не удалось сохранить. Проверьте соединение и попробуйте снова.';
}

function render(config) {
  current = config;
  for (const form of document.querySelectorAll('.admin-build-form')) {
    const platform = form.dataset.platform;
    field(form, 'latest').value = config.latest_build[platform];
    field(form, 'min').value = config.min_build[platform];
  }
  $('#maintenance-enabled').checked = config.maintenance.enabled;
  $('#maintenance-message').value = config.maintenance.message;
  const urls = config.store_urls ?? {};
  $('#app-store-urls').textContent = `Кнопка «Обновить» ведёт в App Store: ${urls.ios ?? '—'}; в Google Play: ${urls.android ?? '—'}.`;
}

function status(error) {
  hide($('#app-saved'));
  hide($('#app-error'));
  if (error) show($('#app-error'), errorText(error));
  else if (error === null) show($('#app-saved'));
}

export function initAppConfig() {
  for (const form of document.querySelectorAll('.admin-build-form')) {
    form.addEventListener('submit', (event) => saveBuilds(event, form));
  }
  $('#maintenance-form').addEventListener('submit', saveMaintenance);
}

export async function loadAppConfig() {
  status();
  try {
    render(await rpc('admin_get_app_config'));
  } catch (error) {
    status(error);
  }
}

async function saveBuilds(event, form) {
  event.preventDefault();
  const platform = form.dataset.platform;
  const latest = Number(field(form, 'latest').value);
  const min = Number(field(form, 'min').value);
  if (!Number.isInteger(latest) || !Number.isInteger(min)) return status({ message: 'BAD_BUILD' });
  if (min > latest) return status({ message: 'MIN_ABOVE_LATEST' });
  const before = current?.min_build?.[platform] ?? 0;
  if (min > before && !confirm(`${platforms[platform]}: сборки ниже ${min} перестанут работать, пока зритель не обновит приложение. Сборка ${min} уже доступна в магазине?`)) return;
  const button = form.querySelector('button');
  button.disabled = true;
  try {
    render(await rpc('admin_set_app_builds', { p_platform: platform, p_latest_build: latest, p_min_build: min }));
    status(null);
  } catch (error) {
    status(error);
  } finally {
    button.disabled = false;
  }
}

async function saveMaintenance(event) {
  event.preventDefault();
  const enabled = $('#maintenance-enabled').checked;
  if (enabled && !current?.maintenance?.enabled
      && !confirm('Включить технические работы? Приложения на iPhone и Android перестанут открывать разделы, пока вы их не выключите.')) return;
  const button = $('#maintenance-form').querySelector('button');
  button.disabled = true;
  try {
    render(await rpc('admin_set_maintenance', { p_enabled: enabled, p_message: $('#maintenance-message').value }));
    status(null);
  } catch (error) {
    status(error);
  } finally {
    button.disabled = false;
  }
}
