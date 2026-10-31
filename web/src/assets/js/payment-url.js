// Includes the exact alternate payment host returned by the authenticated
// T-Bank Init API during the DEMO integration check on 2026-10-26.
export function isPaymentUrl(value) {
  if (typeof value !== 'string') return false;
  try {
    const url = new URL(value);
    return url.protocol === 'https:' && !url.username && !url.password &&
      (!url.port || url.port === '443') &&
      (url.hostname === 'pay.tbank-online.com' || /(^|\.)(tinkoff|tbank)\.ru$/.test(url.hostname));
  } catch {
    return false;
  }
}
