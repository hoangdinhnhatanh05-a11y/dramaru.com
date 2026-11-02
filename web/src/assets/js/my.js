// "Моё": continue watching and the follow list of the signed-in viewer (the same lists as in the app).

import { $, initHeader, sessionUser, show } from './core.js';
import { card, loadContinue, loadMyList, watchUrl } from './catalog-data.js';

async function render() {
  $('#my-loading').hidden = false;
  $('#my-error').hidden = true;
  $('#my-empty').hidden = true;
  $('#my-retry').disabled = true;
  try {
    if (!(await sessionUser())) {
      show($('#my-guest'));
      $('#my-continue').hidden = true;
      $('#my-list').hidden = true;
      return;
    }
    $('#my-guest').hidden = true;
    const [resume, mine] = await Promise.all([loadContinue(), loadMyList()]);
    $('#my-continue').hidden = !resume.length;
    $('#my-list').hidden = !mine.length;
    if (resume.length) {
      $('#continue-grid').replaceChildren(...resume.map((d) => {
        const c = card(d, { note: `Серия ${d.lastEpisode}` });
        c.href = watchUrl(d.id, d.lastEpisode, { resume: true });
        return c;
      }));
      show($('#my-continue'));
    }
    if (mine.length) {
      $('#list-grid').replaceChildren(...mine.map((d) => card(d)));
      show($('#my-list'));
    }
    if (!resume.length && !mine.length) show($('#my-empty'));
    if (['#my-continue','#my-list'].includes(location.hash)) {
      const target = document.getElementById(location.hash.slice(1));
      if (target && !target.hidden) target.scrollIntoView?.({block:'start'});
    }
  } catch {
    show($('#my-error'));
  } finally {
    $('#my-loading').hidden = true;
    $('#my-retry').disabled = false;
  }
}

$('#my-retry').addEventListener('click', render);
initHeader();
render();
