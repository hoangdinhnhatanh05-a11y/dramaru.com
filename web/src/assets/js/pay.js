// /pay/success/ and /pay/fail/: T-Bank sends the buyer back here (TKASSA_SUCCESS_URL / TKASSA_FAIL_URL,
// "?order={orderId}"). The page only reads the order state from the server: the redirect itself
// proves nothing, VIP is switched on by the bank's signed notification (tkassa-notify).

import {
  $, callFunction, fill, formatDate, formatRub, h, initHeader, isPaymentUrl, loadProducts, loginUrl, relogin,
  rpc, sessionUser, UUID,
} from './core.js';

const mode = document.body.dataset.payMode; // 'success' | 'fail'
const params = new URLSearchParams(location.search);
const orderId = params.get('order') ?? params.get('orderId') ?? params.get('OrderId');
const status = $('#status');

const POLL_MS = 2000;
const POLL_FOR_MS = 90000;
// moments (ms) when the server asks T-Bank directly, in case its notification is late
const CHECKS_AT = [4000, 15000, 40000, 75000];

function render(kind, title, text, actions = []) {
  const icon = { ok: '✓', bad: '✕', wait: '…' }[kind];
  fill(status,
    icon ? h('div', { class: `status-icon ${kind}`, 'aria-hidden': 'true' }, icon) : h('div', { class: 'spinner', 'aria-hidden': 'true' }),
    h('h1', {}, title),
    ...[].concat(text).map((t) => h('p', { class: 'lead' }, t)),
    actions.length ? h('div', { class: 'actions' }, actions) : null,
    // the order number confirms the purchase and is what support asks for (ПП 657 p. 17, by analogy)
    UUID.test(orderId ?? '') ? h('p', { class: 'small muted order-number' }, `Номер заказа: ${orderId}`) : null,
  );
}

const button = (href, text, cls = 'btn-primary') => h('a', { class: `btn ${cls}`, href }, text);

async function productTitle(productId) {
  const list = await loadProducts(['vip', 'coins']).catch(() => []);
  return list.find((p) => p.id === productId);
}

async function showPaid(order, user) {
  const product = order.product ?? await productTitle(order.product_id);
  const lines = [];
  if (product?.kind === 'coins') lines.push(`На счёт зачислено ${product.coins + product.bonus_coins} монет.`);
  else if (order.vip_until) lines.push(`ВИП-доступ действует до ${formatDate(order.vip_until)}.`);
  lines.push(product?.kind === 'coins'
    ? `Откройте приложение и войдите с почтой ${user.email}: монеты уже доступны.`
    : `Откройте приложение и войдите с почтой ${user.email}: ВИП-доступ уже работает.`);
  render('ok', 'Оплата прошла', lines, [button('/account/', 'Открыть профиль')]);
}

function showFailed(order) {
  const retry = order?.product_id ? `/vip/?plan=${encodeURIComponent(order.product_id)}` : '/vip/';
  render('bad', 'Оплата не прошла', [
    'Платёж не был завершён. Попробуйте ещё раз или выберите другой способ оплаты.',
    'Если деньги всё же списались, ВИП-доступ включится автоматически, как только банк подтвердит платёж.',
  ], [button(retry, 'Попробовать снова'), button('/support/', 'Помощь', 'btn-secondary')]);
}

function showFinal(order, user) {
  switch (order.status) {
    case 'paid': return showPaid(order, user);
    case 'failed':
    case 'canceled': return showFailed(order);
    case 'refunded':
      return render('bad', 'Платёж возвращён', 'Деньги за этот платёж вернули на вашу карту или счёт.',
        [button('/account/', 'Открыть профиль', 'btn-secondary')]);
    case 'review':
      return render('wait', 'Платёж на проверке', [
        'Банк списал деньги, но нам нужно проверить детали платежа. Обычно это занимает до одного рабочего дня.',
        'Если вопрос не решится, напишите в поддержку и укажите время платежа.',
      ], [button('/support/', 'Помощь', 'btn-secondary')]);
    default: return false;
  }
}

async function check(withBank) {
  if (withBank) {
    // asks T-Bank (GetState) through the server; the result arrives in the order below
    await callFunction('tkassa-init', { action: 'check', orderId }).catch(() => null);
  }
  return rpc('get_payment_order', { p_order_id: orderId });
}

async function run() {
  if (!orderId || !UUID.test(orderId)) {
    render('bad', 'Платёж не найден', 'В ссылке нет номера заказа. Статус платежей показан в профиле.',
      [button('/account/', 'Открыть профиль')]);
    return;
  }
  const here = location.pathname + location.search;
  const user = await sessionUser();
  if (!user) {
    render('wait', 'Войдите, чтобы увидеть статус', 'Войдите с той же почтой, с которой оплачивали. Если оплата прошла, ВИП-доступ уже начислен на этот аккаунт.',
      [button(loginUrl(here), 'Войти')]);
    return;
  }

  const started = Date.now();
  const checks = [...CHECKS_AT];
  // null = not this user's order; undefined = no answer yet (network)
  let order;
  const load = async (withBank) => {
    try {
      return await check(withBank);
    } catch (error) {
      // the server no longer accepts this session: log in again instead of polling forever
      if (error?.status === 401) await relogin(here);
      return order;
    }
  };
  // back from the fail page: ask the bank right away, the notification may not have arrived yet
  order = await load(mode === 'fail');
  for (;;) {
    if (order === null && Date.now() - started > 6000) {
      render('bad', 'Платёж не найден', 'Этот заказ оформлен в другом аккаунте или ссылка неверна.',
        [button('/account/', 'Открыть профиль')]);
      return;
    }
    if (order && showFinal(order, user) !== false) return;
    if (mode === 'fail' && order) return showFailed(order);
    if (Date.now() - started > POLL_FOR_MS) break;
    await new Promise((resolve) => setTimeout(resolve, POLL_MS));
    const elapsed = Date.now() - started;
    const withBank = checks.length && elapsed >= checks[0];
    if (withBank) checks.shift();
    order = await load(withBank);
  }

  // Still open: either the user left the payment form without paying, or the bank's confirmation is
  // late. Say both honestly and let them continue paying on the same order.
  const actions = [];
  if (order?.payment_url && isPaymentUrl(order.payment_url)) actions.push(button(order.payment_url, 'Перейти к оплате'));
  actions.push(h('button', { class: `btn ${actions.length ? 'btn-secondary' : 'btn-primary'}`, type: 'button', onclick: () => location.reload() }, 'Проверить ещё раз'));
  render('wait', 'Заказ ещё не оплачен', [
    order?.amount_kopecks ? `Сумма: ${formatRub(order.amount_kopecks)}.` : '',
    'Если вы не завершили оплату, вернитесь к ней по кнопке ниже.',
    'Если деньги уже списались, ВИП-доступ включится автоматически, как только банк подтвердит платёж. Обычно это занимает несколько минут.',
  ].filter(Boolean), actions);
}

initHeader();
run();
