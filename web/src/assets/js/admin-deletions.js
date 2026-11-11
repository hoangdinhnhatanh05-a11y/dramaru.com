// «Удаление аккаунтов»: deletion requests filed from the apps. Carrying one out needs the account
// email typed again; the server checks it (admin_process_account_deletion), refuses demo and admin
// accounts and keeps payment records without the account.
import { $, h, fill, show, hide, rpc, formatDate, formatDateTime, formatRub } from './core.js';

const PAGE_SIZE = 20;
const statuses = { pending: 'Ждёт удаления', done: 'Удалён', canceled: 'Отменён' };
const sources = { ios: 'iPhone', android: 'Android', web: 'сайт', app: 'приложение' };
let offset = 0;
let request = 0;

function errorText(error) {
  return ({
    FORBIDDEN: 'Нет доступа: этот аккаунт не администратор.',
    REQUEST_NOT_FOUND: 'Запрос не найден. Обновите список.',
    REQUEST_NOT_PENDING: 'Запрос уже обработан или отменён. Обновите список.',
    CONFIRM_EMAIL_MISMATCH: 'Почта не совпадает с почтой аккаунта.',
    DEMO_ACCOUNT: 'Это демо-аккаунт для проверки App Store: его нельзя удалить. Отмените запрос.',
    ADMIN_ACCOUNT: 'Это аккаунт администратора: сначала уберите его из администраторов.',
    BAD_STATUS: 'Выберите статус из списка.',
  })[error?.message] ?? 'Не удалось выполнить действие. Проверьте соединение и попробуйте снова.';
}

export function initDeletions() {
  $('#deletions-filter').addEventListener('change', () => { offset = 0; loadDeletions(); });
  $('#deletions-refresh').addEventListener('click', () => loadDeletions());
  $('#deletions-prev').addEventListener('click', () => { offset = Math.max(0, offset - PAGE_SIZE); loadDeletions(); });
  $('#deletions-next').addEventListener('click', () => { offset += PAGE_SIZE; loadDeletions(); });
}

export async function loadDeletions({ keepMessage = false } = {}) {
  const current = ++request;
  hide($('#deletions-error'));
  if (!keepMessage) hide($('#deletions-saved'));
  $('#deletions-prev').disabled = true;
  $('#deletions-next').disabled = true;
  $('#deletions-count').textContent = 'Загружаем запросы…';
  fill($('#deletions-list'), []);
  try {
    const result = await rpc('admin_list_account_deletions', {
      p_status: $('#deletions-filter').value, p_offset: offset, p_limit: PAGE_SIZE,
    });
    if (current !== request) return;
    if (offset > 0 && offset >= result.total) {
      offset = Math.max(0, Math.floor((result.total - 1) / PAGE_SIZE) * PAGE_SIZE);
      return loadDeletions({ keepMessage });
    }
    $('#deletions-count').textContent = result.total
      ? `${offset + 1}–${offset + result.items.length} из ${result.total}`
      : 'Нет запросов с этим статусом.';
    fill($('#deletions-list'), result.items.map(renderRequest));
    $('#deletions-prev').disabled = offset === 0;
    $('#deletions-next').disabled = offset + result.items.length >= result.total;
  } catch (error) {
    if (current !== request) return;
    $('#deletions-count').textContent = '';
    show($('#deletions-error'), errorText(error));
  }
}

// days until the deadline; negative when it has passed
const daysTo = (iso) => Math.ceil((new Date(iso) - Date.now()) / 86400000);

function deadline(item) {
  const days = daysTo(item.due_at);
  const text = days > 0 ? `осталось ${days} дн.` : days === 0 ? 'срок сегодня' : `просрочено на ${-days} дн.`;
  return h('span', { class: days <= 3 ? 'admin-badge warn' : 'admin-badge' }, `до ${formatDate(item.due_at)} · ${text}`);
}

function snapshotText(snapshot) {
  if (!snapshot || snapshot.account === 'already_absent') return 'Аккаунта уже не было.';
  const parts = [`монет: ${snapshot.coins ?? 0}`];
  if (snapshot.vip_until) parts.push(`ВИП до ${formatDate(snapshot.vip_until)}`);
  parts.push(`оплат: ${snapshot.paid_orders ?? 0} на ${formatRub(snapshot.paid_kopecks ?? 0)}`);
  return `На момент удаления — ${parts.join(', ')}.`;
}

function renderRequest(item) {
  const rowError = h('p', { class: 'alert error', role: 'alert', hidden: true });
  const flags = [
    item.demo_account ? h('span', { class: 'admin-badge warn' }, 'демо App Store') : null,
    item.admin_account ? h('span', { class: 'admin-badge warn' }, 'администратор') : null,
    item.status === 'pending' && !item.account_exists ? h('span', { class: 'admin-badge' }, 'аккаунта уже нет') : null,
  ];
  const facts = [`Запрос ${formatDateTime(item.requested_at)} · ${sources[item.source] ?? item.source}`];
  if (item.status === 'done') facts.push(`удалён ${formatDateTime(item.processed_at)}${item.by_admin_processed ? ' из админ-панели' : ''}`);
  if (item.status === 'canceled') facts.push(`отменён ${formatDateTime(item.canceled_at)}${item.by_admin_canceled ? ' администратором' : ' владельцем'}`);

  const card = h('article', { class: 'card report-card deletion-card', 'data-request-id': item.id },
    h('div', { class: 'report-heading' },
      h('h3', { class: 'deletion-email' }, item.email ?? 'Почта удалена вместе с аккаунтом'),
      h('span', { class: 'admin-badge' }, statuses[item.status] ?? item.status)),
    h('p', { class: 'small muted deletion-facts' }, facts.join(' · ')),
    item.status === 'pending' ? h('p', {}, deadline(item), ' ', ...flags) : (flags.some(Boolean) ? h('p', {}, ...flags) : null),
    item.status === 'done' ? h('p', { class: 'small' }, snapshotText(item.snapshot)) : null,
    rowError);
  if (item.status !== 'pending') return card;

  const email = h('input', { type: 'email', autocomplete: 'off', spellcheck: 'false', 'aria-label': 'Почта аккаунта для подтверждения', placeholder: item.email });
  const remove = h('button', { type: 'button', class: 'btn btn-primary danger-bg', disabled: true }, 'Удалить аккаунт навсегда');
  const cancel = h('button', { type: 'button', class: 'btn btn-secondary' }, 'Отменить запрос');
  const matches = () => email.value.trim().toLowerCase() === (item.email ?? '').trim().toLowerCase();
  email.addEventListener('input', () => { remove.disabled = !matches(); });
  const busy = (on) => { remove.disabled = on || !matches(); cancel.disabled = on; email.disabled = on; };

  remove.addEventListener('click', async () => {
    if (!matches()) return;
    busy(true);
    hide(rowError);
    try {
      await rpc('admin_process_account_deletion', { p_request: item.id, p_confirm_email: email.value });
      show($('#deletions-saved'), `Аккаунт ${item.email} удалён.`);
      await loadDeletions({ keepMessage: true });
    } catch (error) {
      show(rowError, errorText(error));
      busy(false);
    }
  });
  cancel.addEventListener('click', async () => {
    if (!confirm(`Отменить запрос на удаление ${item.email}? Аккаунт останется, владелец сможет отправить новый запрос.`)) return;
    busy(true);
    hide(rowError);
    try {
      await rpc('admin_cancel_account_deletion', { p_request: item.id });
      show($('#deletions-saved'), `Запрос ${item.email} отменён.`);
      await loadDeletions({ keepMessage: true });
    } catch (error) {
      show(rowError, errorText(error));
      busy(false);
    }
  });

  card.append(h('div', { class: 'deletion-confirm' },
    h('label', { class: 'small muted' }, 'Чтобы удалить, введите почту аккаунта ещё раз', email),
    h('div', { class: 'deletion-actions' }, remove, cancel)));
  return card;
}
