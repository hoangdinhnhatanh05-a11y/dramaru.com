// «Push-уведомления»: subscriber stats, broadcast / drama promo composer, and campaign history.
// Every server call goes through admin_* RPCs guarded by is_admin() (MFA aal2).
// All server-provided text is rendered via textContent (h()/fill()), never HTML markup.
import { $, h, fill, show, hide, rpc } from './core.js';

const AUDIENCE_LABEL = {
  all: 'Все устройства',
  ios: 'iPhone',
  android: 'Android',
  web: 'Браузер',
};

const STATUS_LABEL = {
  queued: ['в очереди', 'warn'],
  sent: ['отправлено', 'ok'],
  canceled: ['отменено', ''],
};

let getDramas = () => [];
let lastAuto = { title: '', body: '' };

function errorText(error) {
  return ({
    FORBIDDEN: 'Нет доступа: этот аккаунт не администратор.',
    MFA_REQUIRED: 'Нужен код из приложения-аутентификатора. Обновите страницу.',
    TITLE_REQUIRED: 'Введите заголовок уведомления.',
    TITLE_TOO_LONG: 'Заголовок длиннее 120 символов.',
    BODY_REQUIRED: 'Введите текст уведомления.',
    BODY_TOO_LONG: 'Текст длиннее 300 символов.',
    BAD_AUDIENCE: 'Неизвестная аудитория.',
    DRAMA_NOT_FOUND: 'Выбранный сериал не найден или скрыт.',
    ADULT_NOT_ALLOWED_IOS: 'Сериалы 18+ нельзя отправлять на iPhone (рейтинг App Store 16+).',
    CAMPAIGN_NOT_FOUND: 'Рассылка не найдена.',
  })[error?.message] ?? 'Не удалось выполнить запрос. Проверьте соединение и попробуйте снова.';
}

function setStatus({ error = null, saved = null } = {}) {
  hide($('#push-admin-error'));
  hide($('#push-admin-saved'));
  if (error) show($('#push-admin-error'), errorText(error));
  if (saved) show($('#push-admin-saved'), saved);
}

function selectedDrama() {
  const id = $('#push-drama').value;
  return id ? getDramas().find((d) => d.id === id) ?? null : null;
}

function isAdultDrama(drama) {
  return Number(drama?.age_rating ?? 16) >= 18;
}

function setSelectValue(select, value) {
  for (const option of select.querySelectorAll('option')) {
    option.selected = option.value === value;
    option.toggleAttribute('selected', option.value === value);
  }
}

function renderDramaOptions() {
  const select = $('#push-drama');
  const prev = select.value;
  const published = getDramas().filter((d) => d.is_published !== false);
  fill(select, [
    h('option', { value: '' }, 'Без привязки к сериалу (откроет главную)'),
    ...published.map((d) => h(
      'option',
      { value: d.id },
      isAdultDrama(d) ? `${d.title} (18+)` : d.title,
    )),
  ]);
  if (published.some((d) => d.id === prev)) setSelectValue(select, prev);
}

function updatePreview() {
  const drama = selectedDrama();
  const adult = isAdultDrama(drama);
  const titleInput = $('#push-title').value.trim();
  const bodyInput = $('#push-body').value.trim();
  const warn = $('#push-adult-warn');
  if (adult) show(warn);
  else hide(warn);

  $('#push-preview-title').textContent = adult
    ? 'Новая премьера в DramaRU ✨'
    : (titleInput || 'Заголовок уведомления');
  $('#push-preview-body').textContent = adult
    ? 'Откройте DramaRU, чтобы посмотреть новое поступление.'
    : (bodyInput || 'Текст уведомления появится здесь.');
}

function applySuggestedCopy(drama) {
  const titleEl = $('#push-title');
  const bodyEl = $('#push-body');
  if (!drama) return;
  const nextTitle = isAdultDrama(drama)
    ? 'Новая премьера в DramaRU ✨'
    : `Новинка: «${String(drama.title ?? '').slice(0, 70)}» ✨`;
  const nextBody = isAdultDrama(drama)
    ? 'Откройте DramaRU, чтобы посмотреть новое поступление.'
    : 'Захватывающий мини-сериал уже ждёт вас — начните с 1-й серии!';
  if (!titleEl.value.trim() || titleEl.value === lastAuto.title) titleEl.value = nextTitle;
  if (!bodyEl.value.trim() || bodyEl.value === lastAuto.body) bodyEl.value = nextBody;
  lastAuto = { title: nextTitle, body: nextBody };
}

function renderStats(stats) {
  const box = $('#push-stats');
  if (!stats) return;
  const card = (label, total, reco) => h('div', { class: 'push-stat' },
    h('div', { class: 'small muted' }, label),
    h('strong', {}, String(total ?? 0)),
    h('div', { class: 'small muted' }, `подписаны на новинки: ${reco ?? 0}`),
  );
  fill(box, [
    card('iPhone (APNs)', stats.ios, stats.ios_reco),
    card('Android (FCM)', stats.android, stats.android_reco),
    card('Браузер (Web Push)', stats.web, stats.web_reco),
  ]);
}

function fmtDate(iso) {
  if (!iso) return '—';
  const d = new Date(iso);
  if (Number.isNaN(d.getTime())) return '—';
  return d.toLocaleString('ru-RU', { dateStyle: 'short', timeStyle: 'short' });
}

function renderCampaigns(items) {
  const body = $('#push-campaigns-body');
  if (!items?.length) {
    fill(body, [h('tr', {}, h('td', { colspan: '5', class: 'muted' }, 'Рассылок пока не было.'))]);
    return;
  }
  fill(body, items.map((c) => {
    const [label, cls] = STATUS_LABEL[c.status] ?? [c.status, ''];
    const counts = `${c.sent_count ?? 0} / ${c.target_count ?? 0}`
      + (c.pending_count ? ` (в очереди: ${c.pending_count})` : '')
      + (c.failed_count ? ` · ошибок: ${c.failed_count}` : '');
    return h('tr', {},
      h('td', {},
        h('div', {}, c.title),
        h('div', { class: 'small muted' }, c.body),
        c.drama_title ? h('div', { class: 'small muted' }, `Сериал: ${c.drama_title}${c.is_adult ? ' (18+)' : ''}`) : null,
      ),
      h('td', {}, AUDIENCE_LABEL[c.audience] ?? c.audience),
      h('td', {}, h('span', { class: `admin-badge ${cls}`.trim() }, label)),
      h('td', {}, counts, h('div', { class: 'small muted' }, fmtDate(c.created_at))),
      h('td', { class: 'admin-row-actions' },
        c.status === 'queued'
          ? h('button', {
              type: 'button',
              class: 'btn btn-ghost',
              onclick: () => cancelCampaign(c),
            }, 'Отменить')
          : null,
      ),
    );
  }));
}

async function submitCampaign(event) {
  event.preventDefault();
  setStatus();
  const title = $('#push-title').value.trim();
  const body = $('#push-body').value.trim();
  const drama = selectedDrama();
  const audience = $('#push-audience').value;
  if (!title) return setStatus({ error: { message: 'TITLE_REQUIRED' } });
  if (!body) return setStatus({ error: { message: 'BODY_REQUIRED' } });
  if (isAdultDrama(drama) && audience === 'ios') {
    return setStatus({ error: { message: 'ADULT_NOT_ALLOWED_IOS' } });
  }
  const audText = AUDIENCE_LABEL[audience] ?? audience;
  if (!confirm(`Поставить рассылку «${title}» в очередь (${audText})?`)) return;

  const btn = $('#push-send-btn');
  btn.disabled = true;
  try {
    const res = await rpc('admin_create_push_campaign', {
      p_title: title,
      p_body: body,
      p_drama_id: drama ? drama.id : null,
      p_audience: audience,
    });
    $('#push-title').value = '';
    $('#push-body').value = '';
    setSelectValue($('#push-drama'), '');
    lastAuto = { title: '', body: '' };
    updatePreview();
    await loadPush({ keepStatus: true });
    const count = res?.target_count ?? 0;
    setStatus({
      saved: count > 0
        ? `Рассылка поставлена в очередь для ${count} устройств (mobile: ${res.mobile_targets ?? 0}, web: ${res.web_targets ?? 0}).`
        : 'Рассылка сохранена, но подходящих подписчиков пока нет (0 устройств).',
    });
  } catch (error) {
    setStatus({ error });
  } finally {
    btn.disabled = false;
  }
}

async function cancelCampaign(campaign) {
  if (!confirm(`Отменить рассылку «${campaign.title}»? Неотправленные уведомления будут сняты из очереди.`)) return;
  setStatus();
  try {
    const res = await rpc('admin_cancel_push_campaign', { p_id: campaign.id });
    await loadPush({ keepStatus: true });
    setStatus({ saved: `Рассылка отменена (снято из очереди: ${res?.canceled_jobs ?? 0}).` });
  } catch (error) {
    setStatus({ error });
  }
}

export function initPush(dramasProvider = () => []) {
  getDramas = dramasProvider;
  $('#push-drama').addEventListener('change', () => {
    applySuggestedCopy(selectedDrama());
    updatePreview();
  });
  $('#push-title').addEventListener('input', updatePreview);
  $('#push-body').addEventListener('input', updatePreview);
  $('#push-campaign-form').addEventListener('submit', submitCampaign);
  $('#push-refresh').addEventListener('click', () => loadPush());
  updatePreview();
}

export async function loadPush({ keepStatus = false } = {}) {
  if (!keepStatus) setStatus();
  renderDramaOptions();
  updatePreview();
  try {
    const [stats, campaigns] = await Promise.all([
      rpc('admin_push_stats'),
      rpc('admin_list_push_campaigns', { p_limit: 30 }),
    ]);
    renderStats(stats);
    renderCampaigns(campaigns);
  } catch (error) {
    setStatus({ error });
  }
}
