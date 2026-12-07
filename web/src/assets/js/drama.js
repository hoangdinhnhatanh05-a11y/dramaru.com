// Series page: poster, description, genres, the episode grid (locks for this viewer), similar series.

import { $, cfg, h, initHeader } from './core.js';
import {
  ageGate, ageMark, catalogUrl, episodeGrid, followButton, formatViews, loadDrama, loadEpisodes, loadProgress, loadRelated, loadSeasons, plural,
  poster, row, seasonSwitch, tagChip, UUID, watchUrl,
} from './catalog-data.js';

const staticId = document.body?.dataset?.dramaId ?? '';
const id = staticId || new URLSearchParams(location.search).get('id') || '';
const box = $('#drama');
const hasSsr = Boolean(box.querySelector('.drama-head'));

async function render() {
  if (!UUID.test(id)) {
    box.replaceChildren(h('p', { class: 'alert error' }, 'Сериал не найден.'));
    return;
  }
  let drama;
  let episodes;
  let resume;
  let follow;
  try {
    [drama, episodes, resume, follow] = await Promise.all([
      loadDrama(id), loadEpisodes(id), loadProgress(id).catch(() => null), followButton(id),
    ]);
  } catch {
    if (!hasSsr) box.replaceChildren(h('p', { class: 'alert error' }, 'Не удалось загрузить сериал. Обновите страницу.'));
    return;
  }
  if (!drama) {
    box.replaceChildren(h('p', { class: 'alert error' }, 'Сериал не найден или снят с публикации.'));
    return;
  }
  // 18+: nothing of the series is shown before the viewer confirms their age
  if (!(await ageGate(drama))) {
    location.replace('/');
    return;
  }
  if (!staticId) document.title = `${drama.title} — ${cfg.APP_NAME}`;
  const seasons = await loadSeasons(drama.seasonGroup).catch(() => []);
  $('#crumb-title').textContent = drama.title;

  const count = episodes.length;
  const free = Math.min(drama.free, count);
  const locked = episodes.filter((e) => e.vip).length;
  const indexedGenres = globalThis.window?.SEO_ROUTES?.genres ?? {};
  const genreChips = (drama.tags ?? [])
    .filter((t) => Boolean(indexedGenres[t]))
    .slice(0, 8)
    .map((t) => {
      const c = tagChip(t, false);
      c.href = catalogUrl(t);
      return c;
    });
  box.replaceChildren(
    h('div', { class: 'drama-head' },
      h('div', { class: 'drama-poster' }, poster(drama, { loading: 'eager', alt: `Постер сериала «${drama.title}»` })),
      h('div', { class: 'drama-info' },
        h('h1', {}, drama.title),
        seasons.length > 1 ? seasonSwitch(seasons, drama.id) : null,
        h('p', { class: 'drama-meta' },
          `${count} ${plural(count, 'серия', 'серии', 'серий')}`,
          free ? ` · первые ${free} бесплатно` : '',
          ` · ▶ ${formatViews(drama.views)}`),
        drama.description ? h('p', { class: 'drama-desc' }, drama.description) : null,
        genreChips.length ? h('div', { class: 'chips drama-genres', 'aria-label': 'Жанры сериала' }, genreChips) : null,
        h('div', { class: 'actions' },
          resume && episodes.some((e) => e.order === resume.episode_number)
            ? h('a', { class: 'btn btn-primary', href: watchUrl(drama.id, resume.episode_number, { resume: true }) }, `▶ Продолжить: серия ${resume.episode_number}`)
            : count ? h('a', { class: 'btn btn-primary', href: watchUrl(drama.id, episodes[0].order) }, `▶ Смотреть серию ${episodes[0].order}`) : null,
          follow,
          locked && cfg.ENABLE_COIN_WALLET === true ? h('a', {
            class: 'btn btn-primary', href: watchUrl(drama.id, episodes.find(e => e.vip).order),
          }, 'Открыть за монеты') : null,
          locked ? h('a', { class: 'btn btn-gold', href: '/vip/' }, 'Все серии с ВИП') : null),
        h('p', { class: 'hero-note' }, h('span', { class: 'age-mark' }, ageMark(drama.ageRating)), ' Возрастная категория'))),
    h('section', { class: 'drama-episodes' },
      h('h2', {}, 'Серии'),
      count ? episodeGrid(drama.id, episodes) : h('p', { class: 'muted' }, 'Нет доступных серий.')),
  );

  const similar = await loadRelated(drama.id, 12).catch(() => []);
  if (similar.length) box.append(row('Похожие сериалы', similar));
}

initHeader();
render();

