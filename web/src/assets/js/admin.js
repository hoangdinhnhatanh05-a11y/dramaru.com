// Админ-панель /admin/: сериалы, серии, настройки видео, обновление приложений и техработы,
// запросы на удаление аккаунтов. Данные идут через RPC admin_*
// (проверяют is_admin() на сервере), файлы загружаются в Object Storage по подписанной
// ссылке от функции admin-upload — ключи S3 остаются на сервере.
//
// Правила безопасности те же, что и на остальных страницах (см. core.js):
// - данные с сервера попадают на страницу только через textContent (h()/fill());
// - сервер сам решает, кто админ и что можно сохранить; страница только показывает.

import { $, h, fill, show, hide, rpc, callFunction, verifiedUser, loginUrl, NETWORK_TEXT, initHeader } from './core.js';

import { initDashboard, loadDashboard, setDashboardActive } from './admin-dashboard.js';
import { initReports, loadReports } from './admin-reports.js';
import { initAppConfig, loadAppConfig } from './admin-app-config.js';
import { initDeletions, loadDeletions } from './admin-deletions.js';
import { initPush, loadPush } from './admin-push.js';
import { adminGate } from './admin-mfa.js';

const MAX_BYTES = 5 * 1024 ** 3;

const errorText = (e) => {
  const code = typeof e === 'string' ? e : e?.code ?? e?.message;
  const texts = {
    FORBIDDEN: 'Нет доступа: этот аккаунт не администратор.',
    MFA_REQUIRED: 'Нужен код из приложения-аутентификатора. Обновите страницу.',
    NOT_AUTHENTICATED: 'Войдите снова.',
    TITLE_REQUIRED: 'Введите название.',
    DRAMA_NOT_FOUND: 'Сериал не найден.',
    EPISODE_NOT_FOUND: 'Серия не найдена.',
    NO_VIDEO_SOURCE: 'Выберите файл или вставьте ссылку на видео.',
    BAD_CONTENT_TYPE: 'Такой файл не поддерживается. MP4 играет лучше всего.',
    BAD_SIZE: 'Файл слишком большой (лимит 5 ГБ).',
    BAD_EPISODE_NUMBER: 'Проверьте номер серии.',
    BAD_VIDEO_PATH: 'Не удалось построить путь файла. Используйте название из латинских букв.',
    UPLOAD_NOT_CONFIGURED: 'Хранилище видео не настроено: заполните YC_BUCKET и ключи в functions.env (docs/admin-panel.md).',
    COVERS_NOT_CONFIGURED: 'Бакет обложек не настроен (YC_COVERS_BUCKET).',
    BAD_TITLE: 'Не удалось построить папку из названия. Используйте латиницу или цифры.',
  };
  return texts[code] ?? (code ? `Ошибка: ${code}` : NETWORK_TEXT);
};

const fmtDuration = (s) => (s ? `${Math.floor(s / 60)}:${String(Math.round(s % 60)).padStart(2, '0')}` : '—');

// ---------------------------------------------------------------- загрузка страницы

let dramas = [];

async function init() {
  const user = await verifiedUser();
  if (!user) return denied('Войдите с почтой администратора, чтобы управлять сериалами.');
  // second step: the code of an authenticator app (admin functions need an aal2 session)
  hide($('#admin-loading'));
  if (await adminGate() === 'not_admin') return denied('Этот аккаунт не администратор.');
  show($('#admin-loading'));
  try {
    dramas = await rpc('admin_list_dramas');
  } catch (e) {
    return denied(e.message === 'FORBIDDEN'
      ? 'Этот аккаунт не администратор.'
      : 'Не удалось загрузить список. Обновите страницу.');
  }
  hide($('#admin-loading'));
  show($('#admin-app'));
  renderDramas();
  loadSettings();
  wire();
  setDashboardActive(true);
  loadDashboard();
}

function denied(text) {
  hide($('#admin-loading'));
  $('#denied-text').textContent = text;
  $('#denied-login').href = loginUrl('/admin/');
  show($('#admin-denied'));
}

// ---------------------------------------------------------------- вкладки

function wire() {
  const tabs = document.querySelectorAll('.admin-tab');
  const loaders = {
    dashboard: loadDashboard,
    reports: loadReports,
    app: loadAppConfig,
    push: loadPush,
    deletions: loadDeletions,
  };
  const activateTab = (view) => {
    const target = [...tabs].find((t) => t.dataset.view === view);
    if (!target) return;
    tabs.forEach((t) => t.setAttribute('aria-selected', String(t === target)));
    for (const t of tabs) $(`#view-${t.dataset.view}`).hidden = t !== target;
    setDashboardActive(view === 'dashboard');
    loaders[view]?.();
  };
  initDashboard({ onNavigateTab: activateTab });
  initReports();
  initAppConfig();
  initDeletions();
  initPush(() => dramas);
  tabs.forEach((tab) => tab.addEventListener('click', () => activateTab(tab.dataset.view)));

  $('#drama-new').addEventListener('click', () => openDramaDialog(null));
  $('#drama-cancel').addEventListener('click', () => $('#drama-dialog').close());
  $('#drama-form').addEventListener('submit', saveDrama);
  $('#episodes-back').addEventListener('click', () => {
    $('#episodes-view').hidden = true;
    $('#view-dramas').querySelector('.admin-toolbar').hidden = false;
    $('#dramas-body').closest('.admin-table-card').hidden = false;
  });
  $('#ep-file').addEventListener('change', onFilePicked);
  $('#episode-form').addEventListener('submit', saveEpisode);
  $('#cdn-form').addEventListener('submit', saveSettings);
}

// ---------------------------------------------------------------- сериалы

function renderDramas() {
  fill($('#dramas-body'), dramas.map((d) => h('tr', {},
    h('td', {}, h('a', { class: 'admin-link', href: '#', onclick: (e) => { e.preventDefault(); openEpisodes(d); } }, d.title)),
    h('td', {}, `${d.episode_count}${d.last_episode ? ` (до ${d.last_episode})` : ''}`),
    h('td', {}, String(d.episode_price)),
    h('td', {}, d.is_published ? h('span', { class: 'admin-badge ok' }, 'да') : h('span', { class: 'admin-badge' }, 'скрыт')),
    h('td', { class: 'admin-row-actions' },
      h('button', { class: 'btn btn-ghost', type: 'button', onclick: () => openDramaDialog(d) }, 'Изменить'),
      h('button', { class: 'btn btn-ghost danger', type: 'button', onclick: () => removeDrama(d) }, 'Удалить'),
    ),
  )));
}

function openDramaDialog(d) {
  $('#drama-dialog-title').textContent = d ? 'Изменить сериал' : 'Добавить сериал';
  $('#dr-title').value = d?.title ?? '';
  $('#dr-description').value = d?.description ?? '';
  $('#dr-cover').value = d?.cover_url ?? '';
  $('#dr-orientation').value = String(d?.orientation ?? 0);
  $('#dr-free').value = d?.free_episodes ?? 3;
  $('#dr-price').value = d?.episode_price ?? 10;
  $('#dr-sort').value = d?.sort_order ?? 0;
  $('#dr-tags').value = (d?.tags ?? []).join(', ');
  $('#dr-banner').checked = (d?.sections ?? []).includes('banner');
  $('#dr-published').checked = d?.is_published ?? true;
  hide($('#drama-error'));
  $('#drama-form').dataset.id = d?.id ?? '';
  $('#drama-dialog').showModal();
}

async function saveDrama(e) {
  e.preventDefault();
  hide($('#drama-error'));
  const tags = $('#dr-tags').value.split(',').map((t) => t.trim()).filter(Boolean);
  try {
    await rpc('admin_upsert_drama', {
      p_id: $('#drama-form').dataset.id || null,
      p_title: $('#dr-title').value,
      p_description: $('#dr-description').value,
      p_cover_url: $('#dr-cover').value || null,
      p_orientation: Number($('#dr-orientation').value),
      p_free_episodes: Number($('#dr-free').value) || 0,
      p_episode_price: Number($('#dr-price').value) || 0,
      p_tags: tags,
      p_sections: $('#dr-banner').checked ? ['banner'] : [],
      p_is_published: $('#dr-published').checked,
      p_sort_order: Number($('#dr-sort').value) || 0,
    });
    $('#drama-dialog').close();
    dramas = await rpc('admin_list_dramas');
    renderDramas();
  } catch (err) {
    show($('#drama-error'), errorText(err.message));
  }
}

async function removeDrama(d) {
  if (!confirm(`Удалить «${d.title}» вместе с ${d.episode_count} сериями? Зрители потеряют доступ к покупкам этого сериала. Файлы в хранилище останутся.`)) return;
  try {
    await rpc('admin_delete_drama', { p_id: d.id });
    dramas = await rpc('admin_list_dramas');
    renderDramas();
  } catch (err) {
    alert(errorText(err.message));
  }
}

// ---------------------------------------------------------------- серии

let currentDrama = null;

async function openEpisodes(d) {
  currentDrama = d;
  $('#episodes-title').textContent = d.title;
  $('#episode-form-drama').textContent = `«${d.title}»`;
  $('#view-dramas').querySelector('.admin-toolbar').hidden = true;
  $('#dramas-body').closest('.admin-table-card').hidden = true;
  $('#episodes-view').hidden = false;
  await reloadEpisodes();
}

async function reloadEpisodes() {
  const episodes = await rpc('admin_list_episodes', { p_drama_id: currentDrama.id });
  $('#ep-number').value = (episodes.at(-1)?.episode_number ?? 0) + 1;
  fill($('#episodes-body'), episodes.map((ep) => h('tr', {},
    h('td', {}, String(ep.episode_number)),
    h('td', { class: 'admin-src' },
      ep.video_path ? h('span', { class: 'admin-badge ok', title: ep.video_path }, 'облако') : h('span', { class: 'admin-badge', title: ep.video_url }, 'ссылка'),
      ' ',
      ep.video_path ?? ep.video_url ?? '',
    ),
    h('td', {}, fmtDuration(Number(ep.duration_seconds))),
    h('td', {}, ep.title ?? ''),
    h('td', { class: 'admin-row-actions' },
      h('button', { class: 'btn btn-ghost danger', type: 'button', onclick: () => removeEpisode(ep) }, 'Удалить'),
    ),
  )));
}

async function removeEpisode(ep) {
  if (!confirm(`Удалить серию ${ep.episode_number}? Файл в хранилище останется.`)) return;
  try {
    await rpc('admin_delete_episode', { p_episode_id: ep.id });
    await reloadEpisodes();
  } catch (err) {
    alert(errorText(err.message));
  }
}

// ---------------------------------------------------------------- файл видео

let picked = null; // { file, duration, width, height }

function onFilePicked() {
  picked = null;
  const file = $('#ep-file').files[0];
  $('#ep-file-name').textContent = '';
  if (!file) return;
  if (file.size > MAX_BYTES) {
    $('#ep-file-name').textContent = 'Файл больше 5 ГБ';
    $('#ep-file').value = '';
    return;
  }
  $('#ep-file-name').textContent = `${file.name} · ${(file.size / 1024 / 1024).toFixed(1)} МБ · читаем метаданные…`;

  // длительность и размер кадра — из самого файла, без сервера
  const video = document.createElement('video');
  video.preload = 'metadata';
  video.muted = true;
  video.src = URL.createObjectURL(file);
  video.onloadedmetadata = () => {
    picked = { file, duration: video.duration, width: video.videoWidth, height: video.videoHeight };
    $('#ep-file-name').textContent = `${file.name} · ${(file.size / 1024 / 1024).toFixed(1)} МБ · ${fmtDuration(video.duration)}`;
    URL.revokeObjectURL(video.src);
  };
  video.onerror = () => {
    $('#ep-file-name').textContent = `${file.name} — браузер не смог прочитать видео, попробуйте другой файл`;
  };
}

// PUT по подписанной ссылке: XHR показывает прогресс отправки, fetch — нет
function putWithProgress(url, headers, file, onProgress) {
  return new Promise((resolve, reject) => {
    const xhr = new XMLHttpRequest();
    xhr.open('PUT', url);
    // Content-Length браузер ставит сам и запрещает задавать вручную
    for (const [k, v] of Object.entries(headers)) if (k.toLowerCase() !== 'content-length') xhr.setRequestHeader(k, v);
    xhr.upload.onprogress = (e) => e.lengthComputable && onProgress(e.loaded / e.total);
    xhr.onload = () => (xhr.status >= 200 && xhr.status < 300 ? resolve() : reject(new Error(`HTTP_${xhr.status}`)));
    xhr.onerror = () => reject(new Error('NETWORK'));
    xhr.send(file);
  });
}

// кадр ~1 секунды как обложка серии; неудача — не страшно, серия сохранится без обложки
async function captureCover(file) {
  try {
    const video = document.createElement('video');
    video.preload = 'metadata';
    video.muted = true;
    video.src = URL.createObjectURL(file);
    await new Promise((ok, fail) => { video.onloadedmetadata = ok; video.onerror = fail; setTimeout(fail, 15000); });
    video.currentTime = Math.min(1, (video.duration || 2) / 2);
    await new Promise((ok, fail) => { video.onseeked = ok; video.onerror = fail; setTimeout(fail, 15000); });
    const scale = 540 / video.videoWidth;
    const canvas = document.createElement('canvas');
    canvas.width = 540;
    canvas.height = Math.round(video.videoHeight * scale);
    canvas.getContext('2d').drawImage(video, 0, 0, canvas.width, canvas.height);
    URL.revokeObjectURL(video.src);
    return await new Promise((ok) => canvas.toBlob(ok, 'image/jpeg', 0.82));
  } catch {
    return null;
  }
}

async function uploadToBucket(kind, file, extra, onProgress) {
  const link = await callFunction('admin-upload', {
    kind,
    dramaId: currentDrama.id,
    contentType: file.type || (kind === 'video' ? 'video/mp4' : 'image/jpeg'),
    size: file.size,
    ...extra,
  });
  await putWithProgress(link.url, link.headers, file, onProgress);
  return link;
}

async function saveEpisode(e) {
  e.preventDefault();
  hide($('#episode-error'));
  const number = Number($('#ep-number').value);
  const url = $('#ep-url').value.trim();
  const button = $('#ep-submit');
  const progress = $('#ep-progress');

  if (!picked && !url) return show($('#episode-error'), errorText('NO_VIDEO_SOURCE'));

  button.disabled = true;
  const setProgress = (share, text) => {
    show(progress);
    $('#ep-progress-fill').style.width = `${Math.round(share * 100)}%`;
    $('#ep-progress-text').textContent = text;
  };
  try {
    let videoPath = null;
    let coverUrl = null;
    let duration = null;
    let width = null;
    let height = null;

    if (picked) {
      setProgress(0, 'Запрашиваем ссылку на хранилище…');
      const link = await uploadToBucket('video', picked.file, { episodeNumber: number },
        (share) => setProgress(share * 0.95, `Загружаем видео… ${Math.round(share * 100)}%`));
      videoPath = link.key;
      duration = picked.duration ? Math.round(picked.duration) : null;
      width = picked.width;
      height = picked.height;

      const cover = await captureCover(picked.file);
      if (cover) {
        setProgress(0.95, 'Загружаем обложку…');
        try {
          const coverLink = await uploadToBucket('episode-cover', cover, { episodeNumber: number }, () => {});
          coverUrl = coverLink.publicUrl;
        } catch { /* обложка не обязательна */ }
      }
      setProgress(1, 'Сохраняем серию…');
    }

    await rpc('admin_upsert_episode', {
      p_drama_id: currentDrama.id,
      p_episode_number: number,
      p_title: $('#ep-title').value,
      p_video_path: videoPath,
      p_video_url: videoPath ? null : url,
      p_cover_url: coverUrl,
      p_duration_seconds: duration,
      p_width: width,
      p_height: height,
    });

    $('#ep-file').value = '';
    $('#ep-url').value = '';
    $('#ep-title').value = '';
    picked = null;
    hide(progress);
    await reloadEpisodes();
  } catch (err) {
    hide(progress);
    show($('#episode-error'), errorText(err.code ?? err.message));
  } finally {
    button.disabled = false;
  }
}

// ---------------------------------------------------------------- настройки видео

async function loadSettings() {
  try {
    const s = await rpc('admin_get_cdn_settings');
    $('#cdn-base').value = s.base_url;
    $('#cdn-ttl').value = s.ttl_seconds;
    $('#cdn-token-state').textContent = s.token_set ? '(ключ задан)' : '(ключ не задан)';
  } catch { /* форма останется пустой, сохранение покажет ошибку */ }
}

async function saveSettings(e) {
  e.preventDefault();
  hide($('#cdn-error'));
  hide($('#cdn-saved'));
  const clear = $('#cdn-token-clear').checked;
  const token = $('#cdn-token').value;
  try {
    await rpc('admin_set_cdn_settings', {
      p_base_url: $('#cdn-base').value.trim(),
      p_ttl_seconds: Number($('#cdn-ttl').value) || null,
      p_token: clear ? '' : (token || null),
    });
    show($('#cdn-saved'));
    $('#cdn-token').value = '';
    $('#cdn-token-clear').checked = false;
    await loadSettings();
  } catch (err) {
    show($('#cdn-error'), errorText(err.message));
  }
}

initHeader();
init().catch((e) => {
  hide($('#admin-loading'));
  show($('#admin-error'), NETWORK_TEXT);
  console.error('admin', e);
});
