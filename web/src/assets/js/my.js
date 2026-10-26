// "Моё": continue watching and the follow list of the signed-in viewer (the same lists as in the app).

import { $, initHeader, sessionUser, show } from './core.js';
import { card, loadContinue, loadMyList, watchUrl } from './catalog-data.js';

async function render() {
  if (!(await sessionUser())) {
    show($('#my-guest'));
    return;
  }
  const [resume, mine] = await Promise.all([loadContinue().catch(() => []), loadMyList().catch(() => [])]);
  if (resume.length) {
    $('#continue-grid').replaceChildren(...resume.map((d) => {
      const c = card(d, { note: `Серия ${d.lastEpisode}` });
      c.href = watchUrl(d.id, d.lastEpisode);
      return c;
    }));
    show($('#my-continue'));
  }
  if (mine.length) {
    $('#list-grid').replaceChildren(...mine.map((d) => card(d)));
    show($('#my-list'));
  }
  if (!resume.length && !mine.length) show($('#my-empty'));
}

initHeader();
render();
