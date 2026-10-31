import test from 'node:test';
import assert from 'node:assert/strict';
import { isPaymentUrl } from '../src/assets/js/payment-url.js';

test('accepts HTTPS payment forms returned by T-Bank', () => {
  for (const host of ['securepay.tinkoff.ru', 'securepayments.tinkoff.ru', 'pay.tbank.ru', 'pay.tbank-online.com']) {
    assert.equal(isPaymentUrl(`https://${host}/payment/fixture`), true);
  }
});
test('rejects lookalikes, credentials, non-HTTPS and unexpected ports', () => {
  for (const url of [null, 'http://pay.tbank-online.com/1', 'https://pay.tbank-online.com.evil.test/1',
    'https://tbank.ru.evil.test/1', 'https://tbank.ru@evil.test/1', 'https://user:pass@pay.tbank.ru/1',
    'https://pay.tbank.ru:8443/1', 'javascript:alert(1)']) {
    assert.equal(isPaymentUrl(url), false);
  }
});
