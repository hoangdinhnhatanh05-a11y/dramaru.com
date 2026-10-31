import importlib.util
import os
from pathlib import Path
import smtplib
import unittest
from unittest.mock import patch

spec = importlib.util.spec_from_file_location('worker', Path(__file__).parents[1] / 'scripts/payment_email_worker.py')
worker = importlib.util.module_from_spec(spec)
spec.loader.exec_module(worker)


class PaymentEmailTests(unittest.TestCase):
    def setUp(self):
        self.job = {
            'id': 'mail-id', 'claim_token': 'lease-token', 'recipient': 'buyer@example.invalid',
            'payload': {'order_id': '591cc745-cb1f-4d05-b44a-b77966adf226', 'title': '<script>alert(1)</script>',
                        'amount_kopecks': 19901, 'paid_at': '2026-11-01T00:00:00Z'},
        }
        self.env = patch.dict(os.environ, {'SITE_URL': 'https://dramaru.com', 'SMTP_ADMIN_EMAIL': 'sender@example.invalid',
                                          'SMTP_SENDER_NAME': 'DramaRU', 'SMTP_HOST': 'smtp.example.invalid',
                                          'SMTP_PORT': '465', 'SMTP_USER': 'user', 'SMTP_PASS': 'test-password'})
        self.env.start()
        self.addCleanup(self.env.stop)

    def test_currency_html_escaping_and_stable_message_id(self):
        msg = worker.make_message(self.job)
        self.assertIn('199,01 ₽', msg.get_body(preferencelist=('plain',)).get_content())
        html = msg.get_body(preferencelist=('html',)).get_content()
        self.assertNotIn('<script>', html)
        self.assertIn('&lt;script&gt;', html)
        self.assertEqual(msg['Message-ID'], worker.make_message(self.job)['Message-ID'])

    def test_test_email_cannot_look_like_a_real_purchase(self):
        msg = worker.make_message(self.job, test=True)
        self.assertTrue(msg['Subject'].startswith('[ТЕСТ]'))
        for part in ('plain', 'html'):
            self.assertIn('Оплаты не было', msg.get_body(preferencelist=(part,)).get_content())

    def test_quit_failure_after_data_acceptance_is_success(self):
        with patch.object(worker.smtplib, 'SMTP_SSL') as factory:
            smtp = factory.return_value
            smtp.send_message.return_value = {}
            smtp.quit.side_effect = smtplib.SMTPServerDisconnected('connection closed')
            worker.send_message(worker.make_message(self.job))
            smtp.close.assert_called_once()

    def test_temporary_error_retries_without_logging_raw_smtp_error(self):
        error = smtplib.SMTPDataError(451, b'private recipient details')
        with patch.object(worker, 'send_message', side_effect=error), patch.object(worker, 'rpc') as rpc:
            worker.process_job(self.job)
            params = rpc.call_args.args[1]
            self.assertFalse(params['p_delivered'])
            self.assertTrue(params['p_retryable'])
            self.assertEqual(params['p_error_code'], 'SMTP_451')

    def test_permanent_recipient_failure_is_not_retried(self):
        error = smtplib.SMTPRecipientsRefused({'private@example.invalid': (550, b'no mailbox')})
        self.assertEqual(worker.delivery_failure(error), ('SMTP_RECIPIENT_550', False))

    def test_failed_acknowledgement_does_not_resend_an_accepted_message(self):
        with patch.object(worker, 'send_message') as send, patch.object(worker, 'rpc', side_effect=TimeoutError) as rpc:
            with self.assertRaises(TimeoutError):
                worker.process_job(self.job)
            send.assert_called_once()
            rpc.assert_called_once()
            self.assertTrue(rpc.call_args.args[1]['p_delivered'])


if __name__ == '__main__':
    unittest.main()
