// Account controls share the phone app's wallet, reward, history and consent APIs.
import {
  $, cfg, daysLeft, formatDate, formatDateTime, formatRub, h, hide, initHeader,
  NETWORK_TEXT, rpc, sb, show, signOutHere, verifiedUser,
} from './core.js';
import { avatarUrl, checkinDays, coinText, transactionLabels } from './account-model.js';
import { initBrowserPush } from './push-client.js';

const ORDER_STATUS = { paid:['Оплачен','paid'], pending:['Не оплачен','wait'], new:['Не оплачен','wait'],
  failed:['Не прошёл','bad'], canceled:['Отменён','bad'], refunded:['Возвращён','bad'], review:['На проверке','wait'] };
let wallet = null, activeUser = null, generation = 0, claiming = false, leaving = false;
let checkin = null, marketingGranted = null, savingMarketing = false, deleting = false;
let recommendationsGranted = null, savingRecommendations = false;
let initialAnchor = true;
const requests = { wallet:0, orders:0, coins:0, checkin:0, consents:0 };
const current = (epoch) => epoch === generation && activeUser && !leaving;
const enabled = (name) => cfg[name] === true;

function renderWallet() {
  $('#coin-balance').textContent = wallet ? coinText(wallet.coins ?? 0) : '—';
  $('#profile-vip-badge').hidden = !wallet?.is_vip;
  if (!wallet) {
    $('#vip-state').textContent = 'Не удалось проверить статус доступа.';
    hide($('#vip-action'));
    return;
  }
  const action = $('#vip-action');
  show(action);
  $('#vip-state').textContent = wallet.is_vip
    ? `Действует до ${formatDate(wallet.vip_until)} (осталось дней: ${daysLeft(wallet.vip_until)}).`
    : wallet.vip_until ? `Закончился ${formatDate(wallet.vip_until)}.`
    : 'Не подключён. С ВИП-доступом открыты все серии всех сериалов.';
  action.textContent = cfg.CHECKOUT_ENABLED !== true ? 'О ВИП-доступе'
    : wallet.is_vip ? 'Продлить' : 'Оформить ВИП-доступ';
}

async function loadWallet(epoch) {
  const ticket = ++requests.wallet;
  try {
    const result = await rpc('get_my_wallet');
    if (!current(epoch) || ticket !== requests.wallet) return;
    wallet = result;
  } catch {
    if (!current(epoch) || ticket !== requests.wallet) return;
    wallet = null;
    show($('#account-error'), 'Не удалось обновить баланс и ВИП-доступ. Нажмите «Обновить».');
  }
  renderWallet();
}

async function loadOrders(epoch) {
  const ticket = ++requests.orders;
  hide($('#orders-retry'));
  try {
    const { data, error } = await sb.from('payment_orders')
      .select('id, product_id, product_snapshot, amount_kopecks, status, created_at')
      .order('created_at', { ascending:false }).limit(20);
    if (error) throw error;
    if (!current(epoch) || ticket !== requests.orders) return;
    $('#orders').replaceChildren(...(data?.length ? data.map((order) => {
      const [label, cls] = ORDER_STATUS[order.status] ?? [order.status, 'wait'];
      return h('li', {}, h('span', {class:'order-title'}, order.product_snapshot?.title ?? order.product_id),
        h('span', {class:'order-amount'}, formatRub(order.amount_kopecks)),
        h('span', {class:'order-meta'}, formatDateTime(order.created_at)),
        h('a', {class:`order-status ${cls}`, href:`/pay/success/?order=${encodeURIComponent(order.id)}`}, `${label} · подробнее`));
    }) : [h('li', {class:'muted'}, 'Нет платежей.')]));
  } catch {
    if (!current(epoch) || ticket !== requests.orders) return;
    $('#orders').replaceChildren(h('li', {class:'muted'}, 'Не удалось загрузить историю платежей.'));
    show($('#orders-retry'));
  }
}

async function loadCoins(epoch) {
  if (!enabled('ENABLE_COIN_WALLET')) return;
  const ticket = ++requests.coins;
  hide($('#coins-retry'));
  try {
    const { data, error } = await sb.from('coin_transactions').select('amount, reason, created_at')
      .order('created_at', {ascending:false}).limit(100);
    if (error) throw error;
    if (!current(epoch) || ticket !== requests.coins) return;
    $('#coin-transactions').replaceChildren(...(data?.length ? data.map(tx => h('li', {},
      h('span', {class:'order-title'}, transactionLabels[tx.reason] ?? tx.reason),
      h('span', {class:`order-amount ${tx.amount > 0 ? 'coin-credit' : ''}`}, `${tx.amount > 0 ? '+' : tx.amount < 0 ? '−' : ''}${coinText(tx.amount)}`),
      h('span', {class:'order-meta'}, formatDateTime(tx.created_at))))
      : [h('li', {class:'muted'}, 'Нет операций.')]));
  } catch {
    if (!current(epoch) || ticket !== requests.coins) return;
    $('#coin-transactions').replaceChildren(h('li', {class:'muted'}, 'Не удалось загрузить историю монет.'));
    show($('#coins-retry'));
  }
}

async function loadCheckin(epoch, preserveMessage = false) {
  if (!enabled('ENABLE_DAILY_REWARDS')) return;
  const ticket = ++requests.checkin;
  hide($('#checkin-retry'));
  $('#checkin-claim').disabled = true;
  try {
    const status = await rpc('get_checkin_status');
    if (!current(epoch) || ticket !== requests.checkin) return;
    checkin = status;
    if (!preserveMessage) $('#checkin-message').textContent = '';
    $('#checkin-streak').textContent = status.streak ? `Дней подряд: ${status.streak}` : '';
    $('#checkin-days').replaceChildren(...checkinDays(status).map(day => h('div', {
      class:`checkin-day${day.done ? ' done' : ''}${day.next ? ' next' : ''}`,
      'aria-label':`День ${day.day}: ${day.reward} монет${day.done ? ', получено' : ''}`,
    }, h('strong', {}, day.done ? `✓ +${day.reward}` : `+${day.reward}`), h('small', {}, `День ${day.day}`))));
    $('#checkin-next').textContent = status.claimed_today && status.next_claim_at
      ? `Следующий бонус: ${formatDateTime(status.next_claim_at)}.` : '';
    $('#checkin-claim').textContent = status.claimed_today ? 'Бонус получен' : `Забрать +${status.next_reward} монет`;
    $('#checkin-claim').disabled = claiming || status.claimed_today;
  } catch {
    if (!current(epoch) || ticket !== requests.checkin) return;
    checkin = null;
    $('#checkin-claim').textContent = 'Бонус недоступен';
    $('#checkin-message').textContent = 'Не удалось загрузить ежедневный бонус.';
    show($('#checkin-retry'));
  }
}

$('#checkin-claim').addEventListener('click', async () => {
  if (!activeUser || claiming || !checkin || checkin.claimed_today) return;
  const epoch = generation;
  claiming = true;
  $('#checkin-claim').disabled = true;
  $('#checkin-message').textContent = '';
  try {
    const result = await rpc('claim_daily_checkin');
    if (!current(epoch)) return;
    $('#checkin-message').textContent = `Бонус получен: +${coinText(result.reward)}.`;
  } catch (error) {
    if (!current(epoch)) return;
    $('#checkin-message').textContent = error.code === '23505' || error.message?.includes('ALREADY_CLAIMED')
      ? 'Сегодня бонус уже получен.' : 'Не удалось получить бонус. Проверьте соединение и попробуйте снова.';
  } finally {
    claiming = false;
    if (current(epoch)) await Promise.all([loadWallet(epoch), loadCheckin(epoch, true), loadCoins(epoch)]);
  }
});

async function loadConsents(epoch) {
  const ticket = ++requests.consents;
  $('#marketing-toggle').disabled = true;
  $('#recommendations-toggle').disabled = true;
  hide($('#consents-retry'));
  try {
    const { data, error } = await sb.rpc('get_my_consents');
    if (error) throw error;
    if (!current(epoch) || ticket !== requests.consents) return;
    const latest = Object.fromEntries((data ?? []).map(item => [item.consent_type, item]));
    marketingGranted = Boolean(latest.marketing?.granted);
    $('#marketing-toggle').checked = marketingGranted;
    $('#marketing-toggle').disabled = savingMarketing;
    recommendationsGranted = latest.recommendations?.granted !== false;
    $('#recommendations-toggle').checked = recommendationsGranted;
    $('#recommendations-toggle').disabled = savingRecommendations;
    $('#pd-state').textContent = latest.pd_processing?.granted
      ? `Согласие на обработку персональных данных дано ${formatDateTime(latest.pd_processing.created_at)}.` : '';
  } catch {
    if (!current(epoch) || ticket !== requests.consents) return;
    $('#marketing-state').textContent = 'Не удалось загрузить настройки согласий.';
    show($('#consents-retry'));
  }
}

$('#marketing-toggle').addEventListener('change', async () => {
  if (!activeUser || savingMarketing || marketingGranted === null) return;
  const epoch = generation, requested = $('#marketing-toggle').checked;
  savingMarketing = true;
  $('#marketing-toggle').disabled = true;
  $('#marketing-state').textContent = 'Сохраняем…';
  try {
    await rpc('record_consent', {p_type:'marketing', p_version:cfg.LEGAL_VERSIONS.consent, p_source:'web', p_granted:requested});
    if (current(epoch)) $('#marketing-state').textContent = requested ? 'Подписка включена.' : 'Вы отписались от рассылки.';
  } catch {
    if (current(epoch)) {
      $('#marketing-toggle').checked = marketingGranted;
      $('#marketing-state').textContent = 'Не удалось сохранить. Попробуйте ещё раз.';
    }
  } finally {
    savingMarketing = false;
    if (current(epoch)) await loadConsents(epoch);
  }
});

// Personal recommendations are on unless the account has withdrawn them (server _reco_enabled).
$('#recommendations-toggle').addEventListener('change', async () => {
  if (!activeUser || savingRecommendations || recommendationsGranted === null) return;
  const epoch = generation, requested = $('#recommendations-toggle').checked;
  savingRecommendations = true;
  $('#recommendations-toggle').disabled = true;
  $('#recommendations-state').textContent = 'Сохраняем…';
  try {
    await rpc('record_consent', {p_type:'recommendations', p_version:cfg.LEGAL_VERSIONS.consent, p_source:'web', p_granted:requested});
    if (current(epoch)) $('#recommendations-state').textContent = requested ? 'Персональные рекомендации включены.'
      : 'Персональные рекомендации выключены. Реакции на ленту и выбранные жанры удалены.';
  } catch {
    if (current(epoch)) {
      $('#recommendations-toggle').checked = recommendationsGranted;
      $('#recommendations-state').textContent = 'Не удалось сохранить. Попробуйте ещё раз.';
    }
  } finally {
    savingRecommendations = false;
    if (current(epoch)) await loadConsents(epoch);
  }
});

const dialog = $('#delete-dialog');
let withdrawal = false, withdrawalRecorded = false;
function openDelete(withdraw) {
  if (deleting) return;
  withdrawal = withdraw; withdrawalRecorded = false;
  $('#delete-confirm').checked = false;
  $('#delete-submit').disabled = true;
  $('#delete-title').textContent = withdraw ? 'Отозвать согласие и удалить аккаунт?' : 'Удалить аккаунт?';
  $('#delete-explanation').textContent = withdraw
    ? 'После отзыва согласия аккаунт будет удалён. Вы потеряете доступ к ВИП, монетам, истории просмотров и списку сериалов. Восстановить аккаунт будет нельзя.'
    : 'Аккаунт, ВИП-доступ, монеты, история просмотров и список сериалов будут удалены во всех приложениях. Восстановить аккаунт будет нельзя.';
  $('#delete-submit').textContent = withdraw ? 'Отозвать и удалить' : 'Удалить навсегда';
  hide($('#delete-error'));
  if (wallet?.is_vip) show($('#delete-vip'), `У вас действует ВИП-доступ до ${formatDate(wallet.vip_until)}. После удаления он пропадёт.`);
  else hide($('#delete-vip'));
  dialog.showModal();
}
$('#delete-open').addEventListener('click', () => openDelete(false));
$('#withdraw-open').addEventListener('click', () => openDelete(true));
$('#delete-cancel').addEventListener('click', () => { if (!deleting) dialog.close(); });
dialog.addEventListener('cancel', event => { if (deleting) event.preventDefault(); });
$('#delete-confirm').addEventListener('change', () => { $('#delete-submit').disabled = deleting || !$('#delete-confirm').checked; });
$('#delete-submit').addEventListener('click', async () => {
  if (!$('#delete-confirm').checked || deleting || !activeUser) return;
  deleting = true;
  $('#delete-submit').disabled = true; $('#delete-cancel').disabled = true;
  try {
    if (withdrawal && !withdrawalRecorded) {
      await rpc('record_consent', {p_type:'pd_processing',p_version:cfg.LEGAL_VERSIONS.consent,p_source:'web',p_granted:false});
      withdrawalRecorded = true;
    }
    await rpc('delete_my_account');
  } catch {
    show($('#delete-error'), withdrawalRecorded
      ? 'Согласие отозвано, но аккаунт удалить не удалось. Повторите удаление.'
      : 'Не удалось выполнить действие. Попробуйте ещё раз или напишите в поддержку.');
    deleting = false; $('#delete-submit').disabled = false; $('#delete-cancel').disabled = false;
    return;
  }
  leaving = true; generation++;
  await signOutHere();
  dialog.close(); hide($('#account')); show($('#deleted')); hide($('#account-refresh'));
});

$('#signout').addEventListener('click', () => $('#signout-dialog').showModal());
$('#signout-cancel').addEventListener('click', () => $('#signout-dialog').close());
$('#signout-confirm').addEventListener('click', async () => {
  if (leaving) return;
  leaving = true; generation++;
  $('#signout-confirm').disabled = true;
  await signOutHere();
  location.replace('/account/');
});

async function refreshProfile() {
  if (leaving || claiming || savingMarketing || deleting) return;
  const epoch = ++generation;
  $('#account-refresh').disabled = true; hide($('#account-error'));
  try {
    const user = await verifiedUser();
    if (epoch !== generation || leaving) return;
    if (!user) {
      activeUser = null; hide($('#account')); show($('#account-sign-in'));
      return;
    }
    if (activeUser?.id !== user.id) {
      wallet = null; checkin = null; marketingGranted = null;
      $('#coin-balance').textContent = '—'; $('#profile-vip-badge').hidden = true;
      $('#vip-state').textContent = 'Загружаем…'; hide($('#vip-action'));
      for (const id of ['orders','coin-transactions','checkin-days']) $('#'+id).replaceChildren();
      for (const id of ['checkin-streak','checkin-next','checkin-message','marketing-state','pd-state']) $('#'+id).textContent = '';
      $('#marketing-toggle').checked = false; $('#marketing-toggle').disabled = true;
    }
    activeUser = user; hide($('#account-sign-in')); show($('#account'));
    $('#email').textContent = user.email || '—';
    $('#profile-id').textContent = `ID: ${user.id.slice(0, 8)}`;
    $('#profile-avatar').src = avatarUrl(user.id);
    $('#coin-card').hidden = $('#coin-history').hidden = !enabled('ENABLE_COIN_WALLET');
    $('#checkin-card').hidden = !enabled('ENABLE_DAILY_REWARDS');
    show($('#consents-card'));
    await Promise.all([loadWallet(epoch), loadOrders(epoch), loadCoins(epoch), loadCheckin(epoch), loadConsents(epoch),
      initBrowserPush({user, config:cfg, client:sb, isCurrent:() => Boolean(current(epoch))})]);
    if (current(epoch) && initialAnchor) {
      initialAnchor = false;
      if (['#checkin-card','#coin-history','#browser-notifications'].includes(location.hash)) {
        $(location.hash)?.scrollIntoView?.({block:'start'});
      }
    }
  } catch {
    if (epoch === generation) show($('#account-error'), NETWORK_TEXT);
  } finally {
    if (epoch === generation) { hide($('#account-loading')); $('#account-refresh').disabled = false; }
  }
}
$('#account-refresh').addEventListener('click', refreshProfile);
$('#orders-retry').addEventListener('click', () => loadOrders(generation));
$('#coins-retry').addEventListener('click', () => loadCoins(generation));
$('#checkin-retry').addEventListener('click', () => loadCheckin(generation));
$('#consents-retry').addEventListener('click', () => loadConsents(generation));
sb.auth.onAuthStateChange?.((event, session) => {
  if (!leaving && activeUser && ['SIGNED_IN','SIGNED_OUT'].includes(event) && session?.user?.id !== activeUser.id) {
    generation++; activeUser = null; wallet = null; hide($('#account'));
    setTimeout(refreshProfile, 0);
  }
});
initHeader();
await refreshProfile();
