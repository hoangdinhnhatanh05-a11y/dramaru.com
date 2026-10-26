// Series page: poster, description, genres, the episode grid (locks for this viewer), similar series.

import { $, cfg, h, initHeader, sb, sessionUser } from './core.js';
import {
  ageGate, ageMark, episodeGrid, followButton, formatViews, loadDrama, loadDramas, loadEpisodes, loadSeasons, plural,
  poster, row, seasonSwitch, tagChip, UUID, visible, watchUrl,
} from './catalog-data.js';

// the episode a signed-in viewer stopped at in this series (saved by the app or the site), or 0
async function lastEpisode(dramaId) {
  if (!(await sessionUser())) return 0;
  const { data } = await sb.rpc('get_drama_progress', { p_drama_id: dramaId });
  return Number(data?.episode_number) || 0;
}

const id = new URLSearchParams(location.search).get('id') ?? '';
const box = $('#drama');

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
    [drama, episodes, resume, follow] = await Promise.all([loadDrama(id), loadEpisodes(id), lastEpisode(id), followButton(id)]);
  } catch {
    box.replaceChildren(h('p', { class: 'alert error' }, 'Не удалось загрузить сериал. Обновите страницу.'));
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
  document.title = `${drama.title} — ${cfg.APP_NAME}`;
  const seasons = await loadSeasons(drama.seasonGroup).catch(() => []);
  $('#crumb-title').textContent = drama.title;

  const count = episodes.length;
  const free = Math.min(drama.free, count);
  const locked = episodes.filter((e) => e.vip).length;
  box.replaceChildren(
    h('div', { class: 'drama-head' },
      h('div', { class: 'drama-poster' }, poster(drama, { loading: 'eager' })),
      h('div', { class: 'drama-info' },
        h('h1', {}, drama.title),
        seasons.length > 1 ? seasonSwitch(seasons, drama.id) : null,
        drama.tags.length ? h('div', { class: 'chips' }, drama.tags.map((t) => tagChip(t))) : null,
        h('p', { class: 'drama-meta' },
          `${count} ${plural(count, 'серия', 'серии', 'серий')}`,
          free ? ` · первые ${free} бесплатно` : '',
          ` · ▶ ${formatViews(drama.views)}`),
        drama.description ? h('p', { class: 'drama-desc' }, drama.description) : null,
        h('div', { class: 'actions' },
          resume > 1 && episodes.some((e) => e.order === resume)
            ? h('a', { class: 'btn btn-primary', href: watchUrl(drama.id, resume) }, `▶ Продолжить: серия ${resume}`)
            : count ? h('a', { class: 'btn btn-primary', href: watchUrl(drama.id, 1) }, '▶ Смотреть серию 1') : null,
          follow,
          locked ? h('a', { class: 'btn btn-gold', href: '/vip/' }, 'Все серии с ВИП') : null),
        h('p', { class: 'hero-note' }, h('span', { class: 'age-mark' }, ageMark(drama.ageRating)), ' Создано с использованием технологий искусственного интеллекта.'))),
    h('section', { class: 'drama-episodes' },
      h('h2', {}, 'Серии'),
      count ? episodeGrid(drama.id, episodes) : h('p', { class: 'muted' }, 'Серии скоро появятся.')),
  );

  // similar: other series of the first genre
  if (drama.tags.length) {
    const similar = visible(await loadDramas({ tag: drama.tags[0], limit: 13 }).catch(() => []))
      .filter((d) => d.id !== drama.id).slice(0, 12);
    if (similar.length) box.append(row('Похожие сериалы', similar));
  }
}

initHeader();
render();

