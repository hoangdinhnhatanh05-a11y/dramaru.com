// Profile: e-mail, VIP status, payment history, consents, sign out, account deletion.

import {
  $, cfg, daysLeft, formatDate, formatDateTime, formatRub, h, hide, initHeader, loadProducts,
  NETWORK_TEXT, rpc, sb, show, signOutHere, verifiedUser,
} from './core.js';

const ORDER_STATUS = {
  paid: ['Оплачен', 'paid'],
  pending: ['Не оплачен', 'wait'],
  new: ['Не оплачен', 'wait'],
  failed: ['Не прошёл', 'bad'],
  canceled: ['Отменён', 'bad'],
  refunded: ['Возвращён', 'bad'],
  review: ['На проверке', 'wait'],
};

let wallet = null;

function renderVip() {
  const state = $('#vip-state');
  const action = $('#vip-action');
  if (wallet?.is_vip) {
    const left = daysLeft(wallet.vip_until);
    state.textContent = `Действует до ${formatDate(wallet.vip_until)} (осталось дней: ${left}).`;
    action.textContent = 'Продлить';
  } else {
    state.textContent = wallet?.vip_until
      ? `Закончился ${formatDate(wallet.vip_until)}.`
      : 'Не подключён. С ВИП-доступом открыты все серии всех сериалов.';
    action.textContent = 'Оформить ВИП-доступ';
  }
}

async function renderOrders() {
  const list = $('#orders');
  const [{ data: orders, error }, products] = await Promise.all([
    sb.from('payment_orders')
      .select('id, product_id, amount_kopecks, status, created_at')
      .order('created_at', { ascending: false })
      .limit(20),
    loadProducts(['vip', 'coins']).catch(() => []),
  ]);
  if (error) {
    list.replaceChildren(h('li', { class: 'muted' }, 'Не удалось загрузить историю платежей.'));
    return;
  }
  if (!orders.length) {
    list.replaceChildren(h('li', { class: 'muted' }, 'Платежей пока нет.'));
    return;
  }
  const titles = new Map(products.map((p) => [p.id, p.title]));
  list.replaceChildren(...orders.map((o) => {
    const [label, cls] = ORDER_STATUS[o.status] ?? [o.status, 'wait'];
    const open = o.status === 'pending' || o.status === 'new';
    return h('li', {},
      h('span', { class: 'order-title' }, titles.get(o.product_id) ?? o.product_id),
      h('span', { class: 'order-amount' }, formatRub(o.amount_kopecks)),
      h('span', { class: 'order-meta' }, formatDateTime(o.created_at)),
      open
        ? h('a', { class: `order-status ${cls}`, href: `/pay/success/?order=${encodeURIComponent(o.id)}` }, `${label} · проверить`)
        : h('span', { class: `order-status ${cls}` }, label));
  }));
}

// ------------------------------------------------------------------ consents

// Marketing can be switched on and off here; each change is a new row in the server-side consent log,
// and a withdrawal applies at once (38-FZ art. 18). Hidden if the log is not available.
async function renderConsents() {
  const { data, error } = await sb.rpc('get_my_consents');
  if (error) return;
  const latest = Object.fromEntries((data ?? []).map((r) => [r.consent_type, r]));
  const toggle = $('#marketing-toggle');
  const state = $('#marketing-state');
  toggle.checked = Boolean(latest.marketing?.granted);
  const pd = latest.pd_processing;
  $('#pd-state').textContent = pd?.granted
    ? `Согласие на обработку персональных данных дано ${formatDateTime(pd.created_at)}.`
    : '';
  toggle.addEventListener('change', async () => {
    toggle.disabled = true;
    state.textContent = 'Сохраняем…';
    const { error: saveError } = await sb.rpc('record_consent', {
      p_type: 'marketing', p_version: cfg.LEGAL_VERSIONS.consent, p_source: 'web', p_granted: toggle.checked,
    });
    if (saveError) {
      toggle.checked = !toggle.checked;
      state.textContent = 'Не удалось сохранить. Попробуйте ещё раз.';
    } else {
      state.textContent = toggle.checked ? 'Подписка включена.' : 'Вы отписались от рассылки.';
    }
    toggle.disabled = false;
  });
  const recommendations = $('#recommendations-toggle');
  const recoState = $('#recommendations-state');
  recommendations.checked = latest.recommendations?.granted !== false;
  recommendations.addEventListener('change', async () => {
    const value = recommendations.checked;
    recommendations.disabled = true;
    recoState.textContent = 'Сохраняем…';
    try {
      const { error } = await sb.rpc('record_consent', {
        p_type: 'recommendations', p_version: cfg.LEGAL_VERSIONS.consent,
        p_source: 'web', p_granted: value,
      });
      if (error) throw error;
      recoState.textContent = value ? 'Персональные рекомендации включены.'
        : 'Персональные рекомендации выключены. Реакции на ленту и выбранные жанры удалены.';
    } catch (_) {
      recommendations.checked = !value;
      recoState.textContent = 'Не удалось сохранить. Попробуйте ещё раз.';
    } finally { recommendations.disabled = false; }
  });
  show($('#consents-card'));
}

// ------------------------------------------------------------------ deletion

const dialog = $('#delete-dialog');
const confirmBox = $('#delete-confirm');
const submit = $('#delete-submit');
const deleteError = $('#delete-error');

$('#delete-open').addEventListener('click', () => {
  confirmBox.checked = false;
  submit.disabled = true;
  hide(deleteError);
  // the offer (4.5) requires telling the user about an active paid VIP before deletion
  if (wallet?.is_vip) {
    show($('#delete-vip'), `У вас действует ВИП-доступ до ${formatDate(wallet.vip_until)}. После удаления он пропадёт.`);
  } else {
    hide($('#delete-vip'));
  }
  dialog.showModal();
});
$('#delete-cancel').addEventListener('click', () => dialog.close());
confirmBox.addEventListener('change', () => {
  submit.disabled = !confirmBox.checked;
});
submit.addEventListener('click', async () => {
  if (!confirmBox.checked) return;
  submit.disabled = true;
  submit.textContent = 'Удаляем…';
  try {
    await rpc('delete_my_account');
  } catch (error) {
    show(deleteError, error?.message?.includes('fetch') ? NETWORK_TEXT : 'Не удалось удалить аккаунт. Попробуйте ещё раз или напишите в поддержку.');
    submit.disabled = false;
    submit.textContent = 'Удалить навсегда';
    return;
  }
  await signOutHere();
  dialog.close();
  hide($('#account'));
  show($('#deleted'));
});

$('#signout').addEventListener('click', async () => {
  await signOutHere();
  location.replace('/account/');
});

// ------------------------------------------------------------------ start

initHeader();
let user;
try {
  user = await verifiedUser();
} catch {
  hide($('#account-loading'));
  show($('#account-error'), NETWORK_TEXT);
}
if (user === undefined) {
  // offline: keep the session, the message above says what happened
} else if (!user) {
  // The reader account link lands directly on the account page. Let the user
  // choose sign-in; don't automatically redirect through another landing page.
  await signOutHere();
  hide($('#account-loading'));
  show($('#account-sign-in'));
} else {
  $('#email').textContent = user.email || '—';
  try {
    wallet = await rpc('get_my_wallet');
  } catch {
    show($('#account-error'), 'Не удалось загрузить данные профиля. Обновите страницу.');
  }
  renderVip();
  hide($('#account-loading'));
  show($('#account'));
  renderOrders();
  renderConsents();
}
