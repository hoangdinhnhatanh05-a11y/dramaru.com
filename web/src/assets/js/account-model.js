export function avatarUrl(userId) {
  let sum = 0;
  for (let i = 0; i < userId.length; i++) sum += userId.charCodeAt(i);
  return `/assets/img/avatars/avatar${String(sum % 20).padStart(2, '0')}.png`;
}

export function coinText(amount) {
  const n = Math.abs(Number(amount));
  const form = new Intl.PluralRules('ru').select(n);
  return `${n.toLocaleString('ru-RU')} ${{one:'монета',few:'монеты',many:'монет'}[form] ?? 'монет'}`;
}

export function checkinDays(status) {
  const rewards = Array.isArray(status?.rewards) ? status.rewards : [];
  const taken = !status?.streak || !rewards.length ? 0 : status.claimed_today
    ? (status.streak - 1) % rewards.length + 1 : status.streak % rewards.length;
  return rewards.map((reward, index) => ({ reward, day: index + 1, done: index < taken,
    next: !status.claimed_today && index === status.next_index }));
}

export const transactionLabels = {
  signup_bonus: 'Приветственный бонус', checkin: 'Ежедневный бонус',
  purchase: 'Покупка монет', unlock: 'Открытие серий',
};
