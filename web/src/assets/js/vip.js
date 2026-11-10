// Choosing a VIP pass and starting the T-Kassa payment. The browser sends only the product id:
// the server (tkassa-init -> create_payment_order) decides the price and who pays; the 54-FZ receipt
// goes to the account's e-mail.

import {
  $, callFunction, cfg, formatDate, formatRub, h, hide, initHeader, isPaymentUrl, loadProducts,
  loginUrl, NETWORK_TEXT, perDay, recordConsent, relogin, rpc, sessionUser, show,
} from './core.js';

const form = $('#buy-form');
const payBtn = $('#pay-btn');
const total = $('#total');
const payError = $('#pay-error');
const requested = new URLSearchParams(location.search).get('plan');
const checkoutEnabled = cfg.CHECKOUT_ENABLED === true;

const ERRORS = {
  TOO_MANY_ORDERS: 'Слишком много попыток оплаты. Подождите 10 минут и попробуйте снова.',
  PRODUCT_NOT_FOUND: 'Этот тариф больше недоступен. Обновите страницу и выберите другой.',
  TKASSA_UNAVAILABLE: 'Платёжный сервис временно недоступен. Попробуйте через несколько минут.',
  NETWORK: NETWORK_TEXT,
};

let user = null;
let products = [];
let checkoutConfig = null;
let submitting = false;

const selected = () => products.find((p) => p.id === form.elements.product?.value);

function planCard(p) {
  const days = p.kind === 'vip' ? p.vip_days : 0;
  return h('label', { class: 'plan' },
    h('input', { type: 'radio', name: 'product', value: p.id, onchange: update }),
    p.badge ? h('span', { class: 'plan-badge' }, p.badge) : null,
    h('span', { class: 'plan-title' }, p.title),
    p.description ? h('span', { class: 'plan-desc' }, p.description) : null,
    h('span', { class: 'plan-price' }, formatRub(p.price_rub_kopecks)),
    days ? h('span', { class: 'plan-per-day' }, perDay(p.price_rub_kopecks, days)) : null);
}

function update() {
  const p = selected();
  hide(payError);
  payBtn.disabled = !checkoutEnabled || !p || submitting || Boolean(user && !checkoutConfig);
  total.textContent = p ? formatRub(p.price_rub_kopecks) : '—';
  if (!p) return;
  if (!submitting) payBtn.textContent = user ? `Оплатить ${formatRub(p.price_rub_kopecks)}` : 'Войти и оплатить';
  history.replaceState(null, '', `/vip/?plan=${encodeURIComponent(p.id)}`);
}

async function render() {
  try {
    products = await loadProducts(cfg.SELL_COINS ? ['vip', 'coins'] : ['vip']);
  } catch {
    $('#plans').replaceChildren(h('p', { class: 'alert error' }, 'Не удалось загрузить тарифы. Обновите страницу.'));
    return;
  }
  const vip = products.filter((p) => p.kind === 'vip');
  const coins = products.filter((p) => p.kind === 'coins');
  if (!vip.length && !coins.length) {
    $('#plans').replaceChildren(h('p', { class: 'muted' }, 'Сейчас нет доступных тарифов.'));
    return;
  }
  $('#plans').replaceChildren(h('legend', { class: 'sr-only' }, 'Срок ВИП-доступа'), ...vip.map(planCard));
  if (coins.length) {
    $('#coin-plans').replaceChildren(h('legend', { class: 'sr-only' }, 'Пакеты монет'), ...coins.map(planCard));
    show($('#coins-block'));
  }
  // the plan from the link, otherwise the month (or the first one)
  const initial = products.find((p) => p.id === requested) ?? vip.find((p) => p.id === 'vip_month') ?? products[0];
  form.querySelector(`input[value="${CSS.escape(initial.id)}"]`).checked = true;
  update();
}

async function renderAccount() {
  if (!user) return;
  if (checkoutEnabled) try {
    const configuration = await callFunction('tkassa-init', { action: 'configuration' });
    if (cfg.CHECKOUT_DEMO_ONLY && (configuration?.mode !== 'demo' || configuration.automaticConfirmation !== false)) {
      show($('#payment-mode'), 'Для проверки подключите тестовый терминал Т-Банка.');
      return;
    }
    checkoutConfig = configuration;
    if (checkoutConfig.mode === 'demo') {
      show($('#payment-mode'), 'Тестовая оплата Т-Банка. Реальные деньги не списываются. Используйте только тестовые реквизиты карты.');
    } else if (checkoutConfig.mode === 'local') {
      show($('#payment-mode'), 'Локальная проверка оплаты: банк не вызывается, заказ подтверждается автоматически.');
    }
    update();
  } catch {
    show(payError, 'Платёжный сервис временно недоступен. Обновите страницу и попробуйте снова.');
    payBtn.disabled = true;
  }
  const receipt = $('#receipt-note');
  // 54-FZ art. 1.2 p. 5: the receipt goes to the address the buyer gave before paying
  if (user.email && checkoutConfig?.receiptEnabled) show(receipt, `Кассовый чек будет направлен на адрес электронной почты ${user.email}.`);
  const wallet = await rpc('get_my_wallet').catch(() => null);
  if (wallet?.is_vip) {
    show($('#vip-status'), `ВИП-доступ уже действует до ${formatDate(wallet.vip_until)}. Новый срок добавится к текущему.`);
  }
}

form.addEventListener('submit', async (event) => {
  event.preventDefault();
  if (!checkoutEnabled || submitting || (user && !checkoutConfig)) return;
  const p = selected();
  if (!p) return;
  if (!user) {
    location.assign(loginUrl(`/vip/?plan=${encodeURIComponent(p.id)}`));
    return;
  }
  hide(payError);
  submitting = true;
  payBtn.disabled = true;
  payBtn.textContent = 'Переходим к оплате…';
  try {
    // "Нажимая «Оплатить», вы принимаете условия оферты": log which offer text was accepted
    await recordConsent('terms', cfg.LEGAL_VERSIONS.terms);
    const result = await callFunction('tkassa-init', { productId: p.id });
    if (result?.paymentUrl) {
      if (!isPaymentUrl(result.paymentUrl)) throw Object.assign(new Error('BAD_PAYMENT_URL'), { code: 'BAD_PAYMENT_URL' });
      location.assign(result.paymentUrl);
      return;
    }
    // local test mode (TKASSA_DEV_AUTOCONFIRM): already paid, no payment form
    if (checkoutConfig.mode !== 'local' || result?.status !== 'paid') throw new Error('MISSING_PAYMENT_URL');
    location.assign(`/pay/success/?order=${encodeURIComponent(result.orderId)}`);
  } catch (error) {
    submitting = false;
    if (['ACCOUNT_REQUIRED', 'CONTACT_REQUIRED', 'NOT_AUTHENTICATED', 'HTTP_401'].includes(error.code)) {
      await relogin(`/vip/?plan=${encodeURIComponent(p.id)}`);
      return;
    }
    update();
    show(payError, ERRORS[error.code] ?? 'Не удалось начать оплату. Попробуйте ещё раз через несколько минут.');
  }
});

// back from the payment form with the browser button: the page may come from the cache
window.addEventListener('pageshow', (event) => {
  if (event.persisted) {
    submitting = false;
    update();
  }
});

user = await sessionUser();
initHeader();
if (checkoutEnabled) await render();
else {
  form.hidden = true;
  show($('#checkout-paused'));
}
renderAccount();
