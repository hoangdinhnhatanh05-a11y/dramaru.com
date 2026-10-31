import { $, loginUrl, rpc, sessionUser } from './core.js';
import { watchUrl } from './watch-state.js';

export function initEpisodeReport(getEpisode, pause) {
  const dialog = $('#report-dialog');
  const form = $('#report-form');
  const kind = $('#report-kind');
  const description = $('#report-description');
  const submit = $('#report-submit');
  const error = $('#report-error');
  let target = null;
  let owner = null;
  let busy = false;
  let opening = false;

  const showError = (text) => { error.textContent = text; error.hidden = false; };
  const updateDescription = () => {
    description.required = kind.value === 'other';
    $('#report-description-hint').textContent = description.required ? '(обязательно)' : '(необязательно)';
  };
  kind.addEventListener('change', updateDescription);
  $('#report-close').addEventListener('click', () => dialog.close());
  $('#report-open').addEventListener('click', async () => {
    if (busy || opening || dialog.open) return;
    target = getEpisode();
    if (!target) return;
    pause();
    opening = true;
    try {
      owner = await sessionUser();
      form.reset();
      updateDescription();
      error.hidden = true;
      $('#report-status').hidden = true;
      $('#report-episode').textContent = `${target.title} · Серия ${target.order}`;
      $('#report-guest').hidden = Boolean(owner);
      form.hidden = !owner;
      $('#report-login').href = loginUrl(watchUrl(target.dramaId, target.order, { resume: true }));
      dialog.showModal();
    } finally { opening = false; }
  });

  form.addEventListener('submit', async (event) => {
    event.preventDefault();
    if (busy || !target || !owner) return;
    const text = description.value.trim();
    if (kind.value === 'other' && !text) {
      showError('Опишите, пожалуйста, проблему.');
      description.focus();
      return;
    }
    if (text.length > 1000) return showError('Описание не должно превышать 1000 символов.');
    const payload = {
      p_episode_id: target.id, p_kind: kind.value, p_description: text,
      p_position_seconds: Math.max(0, Math.min(86400, Math.floor(target.seconds) || 0)), p_platform: 'web',
    };
    busy = true;
    submit.disabled = true;
    error.hidden = true;
    try {
      if ((await sessionUser())?.id !== owner.id) {
        showError('Аккаунт изменился. Закройте окно и войдите снова.');
        return;
      }
      await rpc('submit_episode_report', payload);
      dialog.close();
      $('#report-status').textContent = 'Спасибо! Сообщение отправлено команде поддержки.';
      $('#report-status').hidden = false;
    } catch (e) {
      const message = String(e?.message ?? '');
      showError(message.includes('TOO_MANY_REPORTS')
        ? 'Слишком много сообщений. Попробуйте через час.'
        : message.includes('NOT_AUTHENTICATED') || e?.status === 401
          ? 'Войдите снова, чтобы отправить сообщение.'
          : 'Не удалось отправить сообщение. Проверьте соединение и попробуйте ещё раз.');
    } finally {
      busy = false;
      submit.disabled = false;
    }
  });
}
