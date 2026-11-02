#!/usr/bin/env python3
"""Deliver committed payment confirmations via SMTP. Standard library only."""
import argparse
from datetime import datetime, timedelta, timezone
from email.message import EmailMessage
from email.utils import formataddr, formatdate
import html
import json
import logging
import os
from pathlib import Path
import signal
import smtplib
import ssl
import threading
import time
import urllib.error
import urllib.request
from urllib.parse import urlsplit
import uuid

LOG = logging.getLogger('payment-email')
HEARTBEAT = Path('/tmp/payment-email-heartbeat')
STOP = threading.Event()


def rpc(name, params):
    key = os.environ['SUPABASE_SERVICE_ROLE_KEY']
    request = urllib.request.Request(
        os.environ['SUPABASE_URL'].rstrip('/') + '/rest/v1/rpc/' + name,
        data=json.dumps(params).encode(),
        headers={'apikey': key, 'Authorization': 'Bearer ' + key, 'Content-Type': 'application/json'},
    )
    with urllib.request.urlopen(request, timeout=20) as response:
        return json.loads(response.read())


def make_message(job, *, test=False):
    payload = job['payload']
    order_id = str(uuid.UUID(str(payload['order_id'])))
    amount = int(payload['amount_kopecks'])
    if amount <= 0:
        raise ValueError('Invalid payment amount')
    money = f'{amount // 100:,}'.replace(',', ' ') + f',{amount % 100:02d} ₽'
    paid = datetime.fromisoformat(payload['paid_at'].replace('Z', '+00:00'))
    if paid.tzinfo is None:
        raise ValueError('Payment time requires a timezone')
    paid_text = paid.astimezone(timezone(timedelta(hours=3))).strftime('%d.%m.%Y %H:%M МСК')
    title = str(payload['title'])
    site = os.environ.get('SITE_URL', 'https://dramaru.com').rstrip('/')
    parsed = urlsplit(site)
    if parsed.scheme != 'https' or not parsed.hostname or parsed.username or parsed.password:
        raise ValueError('SITE_URL must be an HTTPS URL')
    sender = os.environ['SMTP_ADMIN_EMAIL']
    message = EmailMessage()
    message['From'] = formataddr((os.environ.get('SMTP_SENDER_NAME', 'DramaRU'), sender))
    message['To'] = job['recipient']
    message['Reply-To'] = sender
    message['Subject'] = ('[ТЕСТ] ' if test else '') + 'DramaRU — оплата подтверждена'
    message['Date'] = formatdate(localtime=False, usegmt=True)
    message['Message-ID'] = f'<dramaru-{"test" if test else "payment"}-{order_id}@{parsed.hostname}>'
    notice = 'Это тестовое письмо. Оплаты не было, доступ не менялся.\n\n' if test else ''
    body = (
        notice + 'Оплата подтверждена. Спасибо за покупку в DramaRU!\n\n'
        f'Покупка: {title}\nСумма: {money}\nНомер заказа: {order_id}\nВремя: {paid_text}\n\n'
        f'Ваш аккаунт: {site}/account/\n\n'
        'Это информационное подтверждение оплаты, не кассовый чек.\n'
        f'Если нужна помощь, ответьте на это письмо: {sender}\n'
    )
    message.set_content(body)
    esc = html.escape
    banner = '<p><strong>' + esc(notice.strip()) + '</strong></p>' if test else ''
    message.add_alternative(
        '<!doctype html><html lang="ru"><body style="font-family:Arial,sans-serif;line-height:1.6">'
        '<h1>DramaRU</h1>' + banner + '<h2>Оплата подтверждена</h2><p>Спасибо за покупку!</p>'
        f'<p><strong>Покупка:</strong> {esc(title)}<br><strong>Сумма:</strong> {esc(money)}<br>'
        f'<strong>Номер заказа:</strong> {esc(order_id)}<br><strong>Время:</strong> {esc(paid_text)}</p>'
        f'<p><a href="{esc(site, quote=True)}/account/">Открыть аккаунт</a></p>'
        '<p>Это информационное подтверждение оплаты, не кассовый чек.</p>'
        f'<p>Если нужна помощь, ответьте на это письмо: {esc(sender)}</p></body></html>',
        subtype='html',
    )
    return message


def send_message(message):
    port = int(os.environ.get('SMTP_PORT', '465'))
    context = ssl.create_default_context()
    kwargs = {'host': os.environ['SMTP_HOST'], 'port': port, 'timeout': 25}
    smtp = smtplib.SMTP_SSL(**kwargs, context=context) if port == 465 else smtplib.SMTP(**kwargs)
    try:
        if port != 465:
            smtp.starttls(context=context)
        smtp.login(os.environ['SMTP_USER'], os.environ['SMTP_PASS'])
        refused = smtp.send_message(message)
        if refused:
            raise smtplib.SMTPRecipientsRefused(refused)
        # DATA acceptance is the success boundary. A lost QUIT reply must not retry mail.
    finally:
        try:
            smtp.quit()
        except (OSError, smtplib.SMTPException):
            smtp.close()


def delivery_failure(error):
    """Return a non-sensitive diagnostic and whether retrying is appropriate."""
    if isinstance(error, smtplib.SMTPRecipientsRefused):
        codes = [int(reply[0]) for reply in error.recipients.values()]
        return 'SMTP_RECIPIENT_' + str(codes[0]), any(code < 500 for code in codes)
    if isinstance(error, smtplib.SMTPAuthenticationError):
        return 'SMTP_AUTH_' + str(error.smtp_code), True
    if isinstance(error, smtplib.SMTPResponseException):
        return 'SMTP_' + str(error.smtp_code), error.smtp_code < 500
    if isinstance(error, (ValueError, KeyError, TypeError)):
        return 'INVALID_MESSAGE', False
    return type(error).__name__, True


def process_job(job):
    try:
        send_message(make_message(job))
    except Exception as error:
        code, retryable = delivery_failure(error)
        rpc('finish_payment_email', {
            'p_id': job['id'], 'p_claim_token': job['claim_token'], 'p_delivered': False,
            'p_error_code': code, 'p_retryable': retryable,
        })
        LOG.warning('delivery_failed id=%s code=%s retryable=%s', job['id'], code, retryable)
        return
    # Deliberately outside the SMTP try: if acknowledgement fails, retain the lease
    # instead of immediately retrying a message already accepted by the SMTP server.
    acknowledged = rpc('finish_payment_email', {
        'p_id': job['id'], 'p_claim_token': job['claim_token'], 'p_delivered': True,
    })
    LOG.info('smtp_accepted id=%s recorded=%s', job['id'], acknowledged)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--healthcheck', action='store_true')
    parser.add_argument('--send-test', metavar='EMAIL')
    args = parser.parse_args()
    if args.healthcheck:
        return 0 if HEARTBEAT.exists() and time.time() - HEARTBEAT.stat().st_mtime < 180 else 1
    logging.basicConfig(level=logging.INFO, format='%(asctime)s %(levelname)s %(message)s')
    if args.send_test:
        job = {'recipient': args.send_test, 'payload': {
            'order_id': str(uuid.uuid4()), 'title': 'Тестовый ВИП-доступ (без покупки)',
            'amount_kopecks': 19900, 'paid_at': datetime.now(timezone.utc).isoformat(),
        }}
        send_message(make_message(job, test=True))
        LOG.info('Test email accepted by SMTP; no payment/order was created')
        return 0
    signal.signal(signal.SIGTERM, lambda *_: STOP.set())
    signal.signal(signal.SIGINT, lambda *_: STOP.set())
    while not STOP.is_set():
        try:
            if os.environ.get('PAYMENT_EMAIL_ENABLED', 'false').lower() == 'true':
                for _ in range(5):
                    if STOP.is_set():
                        break
                    jobs = rpc('claim_payment_emails', {
                        'p_limit': 1,
                        'p_hourly_limit': int(os.environ.get('PAYMENT_EMAIL_MAX_PER_HOUR', '20')),
                    })
                    if not jobs:
                        break
                    process_job(jobs[0])
            HEARTBEAT.touch()
        except Exception as error:
            # Never log exception bodies: HTTP/SMTP responses can contain recipient addresses.
            LOG.error('worker_cycle_failed code=%s', type(error).__name__)
        STOP.wait(30)
    return 0


if __name__ == '__main__':
    raise SystemExit(main())
