// Reports are private: all reads and updates are authorized by admin_* RPCs.
import { $, h, fill, show, hide, rpc } from './core.js';

const PAGE_SIZE = 20;
const kinds = {
  playback: 'Видео не воспроизводится',
  audio: 'Проблема со звуком',
  subtitles: 'Проблема с субтитрами',
  wrong_episode: 'Не та серия',
  other: 'Другая проблема',
};
const statuses = { new: 'Новое', in_progress: 'В работе', resolved: 'Решено' };
let offset = 0;
let request = 0;

function errorText(error) {
  return ({
    FORBIDDEN: 'Нет доступа к сообщениям.',
    REPORT_NOT_FOUND: 'Сообщение больше не существует. Обновите список.',
    BAD_REPORT_STATUS: 'Выберите статус из списка.',
    BAD_REPORT_NOTE: 'Заметка должна быть не длиннее 1000 символов.',
  })[error?.message] ?? 'Не удалось выполнить действие. Проверьте соединение и попробуйте снова.';
}

export function initReports() {
  $('#reports-filter').addEventListener('change', () => { offset = 0; loadReports(); });
  $('#reports-refresh').addEventListener('click', () => loadReports());
  $('#reports-prev').addEventListener('click', () => { offset = Math.max(0, offset - PAGE_SIZE); loadReports(); });
  $('#reports-next').addEventListener('click', () => { offset += PAGE_SIZE; loadReports(); });
}

export async function loadReports() {
  const current = ++request;
  hide($('#reports-error'));
  hide($('#reports-saved'));
  $('#reports-prev').disabled = true;
  $('#reports-next').disabled = true;
  $('#reports-count').textContent = 'Загружаем сообщения…';
  fill($('#reports-list'), []);
  try {
    const result = await rpc('admin_list_episode_reports', {
      p_status: $('#reports-filter').value, p_offset: offset, p_limit: PAGE_SIZE,
    });
    if (current !== request) return;
    if (offset > 0 && offset >= result.total) {
      offset = Math.max(0, Math.floor((result.total - 1) / PAGE_SIZE) * PAGE_SIZE);
      return loadReports();
    }
    $('#reports-count').textContent = result.total
      ? `${offset + 1}–${offset + result.items.length} из ${result.total}`
      : 'Сообщений с этим статусом пока нет.';
    fill($('#reports-list'), result.items.map(renderReport));
    $('#reports-prev').disabled = offset === 0;
    $('#reports-next').disabled = offset + result.items.length >= result.total;
  } catch (error) {
    if (current !== request) return;
    $('#reports-count').textContent = '';
    show($('#reports-error'), errorText(error));
  }
}

function renderReport(report) {
  const time = `${Math.floor(report.position_seconds / 60)}:${String(report.position_seconds % 60).padStart(2, '0')}`;
  const status = h('select', { 'aria-label': 'Статус сообщения' },
    Object.entries(statuses).map(([value, label]) => h('option', { value }, label)));
  status.value = report.status;
  const note = h('textarea', { rows: '2', maxlength: '1000', 'aria-label': 'Заметка для команды' });
  note.value = report.admin_note;
  const rowError = h('p', { class: 'alert error', role: 'alert', hidden: true });
  const save = h('button', { type: 'button', class: 'btn btn-primary' }, 'Сохранить');
  save.addEventListener('click', async () => {
    save.disabled = true;
    status.disabled = true;
    note.disabled = true;
    hide(rowError);
    hide($('#reports-saved'));
    try {
      await rpc('admin_update_episode_report', {
        p_report_id: report.id, p_status: status.value, p_admin_note: note.value,
      });
      await loadReports();
      show($('#reports-saved'));
    } catch (error) {
      show(rowError, errorText(error));
    } finally {
      save.disabled = false;
      status.disabled = false;
      note.disabled = false;
    }
  });
  const reporter = report.reporter_email || (report.user_id ? `Гость · ${report.user_id.slice(0, 8)}` : 'Аккаунт удалён');
  return h('article', { class: 'card report-card', 'data-report-id': report.id },
    h('div', { class: 'report-heading' },
      h('h3', {}, `${report.drama_title} · Серия ${report.episode_number}`),
      h('span', { class: 'admin-badge' }, statuses[report.status])),
    h('p', { class: 'small muted' }, `${new Date(report.created_at).toLocaleString('ru-RU')} · ${reporter} · ${report.platform}`),
    h('p', {}, `${kinds[report.kind] ?? report.kind} · Момент ${time}`),
    report.description ? h('p', { class: 'report-message' }, report.description) : null,
    report.episode_id && report.drama_id
      ? h('a', { class: 'admin-link', href: `/watch/?id=${encodeURIComponent(report.drama_id)}&ep=${report.episode_number}`, target: '_blank', rel: 'noopener' }, 'Открыть серию')
      : h('p', { class: 'small muted' }, 'Серия удалена из каталога'),
    h('div', { class: 'report-controls' },
      h('label', {}, 'Статус', status),
      h('label', {}, 'Заметка для команды', note)),
    rowError,
    save);
}
