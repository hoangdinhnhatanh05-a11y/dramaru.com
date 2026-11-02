import { $, cfg, sb, verifiedUser, sessionUser } from './core.js';
import { coinText } from './account-model.js';

// Opening this dialog never spends coins. Each choice shows a server quote and requires a tap.
export function initCoinUnlock({getTarget,onUnlocked}) {
  const open=$('#unlock-open'), dialog=$('#unlock-dialog'), message=$('#unlock-message');
  const single=$('#unlock-single'), all=$('#unlock-all'), cancel=$('#unlock-cancel');
  const vip=$('#unlock-vip');
  let generation=0, quoteRequest=0, context=null, busy=false, spending=false;
  const supported=cfg.ENABLE_COIN_WALLET===true;
  function invalidate() {
    generation++; quoteRequest++; context=null;
    if(dialog.open)dialog.close();
  }
  function update() { invalidate(); open.hidden=!supported; }
  async function boundRpc(name,params,session) {
    const controller=new AbortController(), timer=setTimeout(()=>controller.abort(),15000);
    try {
      const {data,error}=await sb.rpc(name,params).setHeader('Authorization',`Bearer ${session.access_token}`).abortSignal(controller.signal);
      if(error)throw error;
      return data;
    } finally {clearTimeout(timer);}
  }
  async function load(epoch,owner,session,target) {
    const request=++quoteRequest;context=null;$('#unlock-retry').hidden=true;
    single.disabled=all.disabled=true; message.textContent='Загружаем стоимость…';
    try {
      const {data:{session:activeSession}}=await sb.auth.getSession();
      if(epoch!==generation || activeSession?.user.id!==owner)return;
      session=activeSession;
      const [quote,episodes]=await Promise.all([
        boundRpc('get_unlock_quote',{p_drama_id:target.dramaId},session),
        boundRpc('get_drama_list',{p_drama_id:target.dramaId},session),
      ]);
      const currentUser=await sessionUser();
      if(epoch!==generation || request!==quoteRequest || currentUser?.id!==owner)return;
      const locked=episodes.filter(e=>e.vip);
      const selected=episodes.find(e=>e.vid===target.episodeId);
      if(!selected)throw new Error('EPISODE_NOT_FOUND');
      if(!selected.vip) {
        dialog.close(); await onUnlocked(target.order); return;
      }
      if(!Number.isInteger(quote?.episode_price)||!Number.isInteger(quote?.all_price)||!Number.isInteger(quote?.coins))throw new Error('BAD_QUOTE');
      // If another device unlocked episodes between these reads, reload instead of quoting a different set.
      if(locked.length!==quote.locked_count)throw new Error('STALE_QUOTE');
      context={epoch,owner,session,target,quote,ids:locked.map(e=>e.vid)};
      $('#unlock-balance').textContent=`На балансе: ${coinText(quote.coins)}.`;
      $('#unlock-title').textContent=`Открыть серию ${target.order}?`;
      single.textContent=`Открыть серию · ${coinText(quote.episode_price)}`;
      all.textContent=`Открыть все оставшиеся (${locked.length}) · ${coinText(quote.all_price)}`;
      all.hidden=locked.length<2;
      single.disabled=quote.coins<quote.episode_price;
      all.disabled=quote.coins<quote.all_price;
      message.textContent=single.disabled?'Недостаточно монет. Получите ежедневный бонус в профиле.':'Монеты спишутся после нажатия на выбранную кнопку.';
      $('#unlock-reward').hidden=!cfg.ENABLE_DAILY_REWARDS;
      $('#unlock-retry').hidden=true;
    } catch {
      if(epoch===generation && request===quoteRequest) {message.textContent='Не удалось загрузить стоимость. Попробуйте ещё раз.';$('#unlock-retry').hidden=false;}
    }
  }
  open.addEventListener('click',async()=>{
    if(busy || !supported)return;
    busy=true;open.disabled=true;
    const epoch=++generation;
    context=null;single.disabled=all.disabled=true;
    $('#unlock-balance').textContent='';$('#unlock-reward').hidden=true;$('#unlock-retry').hidden=true;
    try {
      const target=getTarget();
      const owner=await verifiedUser();
      if(epoch!==generation)return;
      if(!owner){location.assign(`/login/?next=${encodeURIComponent(location.pathname+location.search)}`);return;}
      const {data:{session}}=await sb.auth.getSession();
      if(session?.user.id!==owner.id || epoch!==generation)return;
      context=null;$('#unlock-balance').textContent='';$('#unlock-reward').hidden=true;$('#unlock-retry').hidden=true;
      single.disabled=all.disabled=true;cancel.disabled=false;
      dialog.showModal();
      await load(epoch,owner.id,session,target);
      $('#unlock-retry').onclick=()=>load(epoch,owner.id,session,target);
    } catch { if(epoch===generation){message.textContent='Не удалось проверить аккаунт. Попробуйте ещё раз.';dialog.showModal();} }
    finally {busy=false;open.disabled=false;}
  });
  async function spend(everything) {
    if(busy || !context)return;
    const c=context, cost=everything?c.quote.all_price:c.quote.episode_price;
    if(c.quote.coins<cost)return;
    busy=spending=true;single.disabled=all.disabled=cancel.disabled=true;$('#unlock-retry').hidden=true;
    vip.setAttribute('aria-disabled','true');
    message.textContent='Открываем серии…';
    try {
      const owner=await verifiedUser();
      if(c.epoch!==generation || owner?.id!==c.owner){invalidate();return;}
      const {data:{session}}=await sb.auth.getSession();
      if(session?.user.id!==c.owner || c.epoch!==generation){invalidate();return;}
      await boundRpc('unlock_episodes_checked',{p_drama_id:c.target.dramaId,
        p_episode_ids:everything?c.ids:[c.target.episodeId],p_max_cost:cost},session);
      const latestUser=await sessionUser();
      if(c.epoch!==generation || latestUser?.id!==c.owner)return;
      dialog.close(); context=null;
      await onUnlocked(c.target.order);
    } catch(error) {
      if(c.epoch!==generation)return;
      // Refresh is safe after a lost response: already-open episodes never cost coins twice.
      const changed=error.message?.includes('PRICE_CHANGED');
      message.textContent=changed?'Стоимость изменилась. Обновите стоимость перед подтверждением.'
        :error.message?.includes('INSUFFICIENT_COINS')?'Баланс изменился. Обновите стоимость или получите ежедневный бонус.'
        :'Не удалось получить подтверждение. Проверьте доступ и баланс перед повторной попыткой.';
      context=null;
      $('#unlock-retry').hidden=false;
      $('#unlock-retry').onclick=()=>load(c.epoch,c.owner,c.session,c.target);
    } finally {busy=spending=false;cancel.disabled=false;vip.removeAttribute('aria-disabled');}
  }
  single.addEventListener('click',()=>spend(false));
  all.addEventListener('click',()=>spend(true));
  vip.addEventListener('click',event=>{if(spending)event.preventDefault();});
  cancel.addEventListener('click',()=>{if(!spending)invalidate();});
  dialog.addEventListener('cancel',event=>{if(spending)event.preventDefault();else invalidate();});
  return {update,invalidate};
}
