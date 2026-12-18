#!/usr/bin/env python3
"""Unit tests for the SMS parser. Run:  python3 tests/test_parser.py"""
import json
import os
import sqlite3
import subprocess
import sys
import tempfile
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(ROOT, "src"))
os.environ.pop("PI_RULES_JSON", None)
import bot  # noqa: E402


class Parser(unittest.TestCase):
    def test_vf_received_arabic(self):
        p = bot.parse("تم استلام مبلغ 250.00 جنيه من 01001234567. رصيدك الحالي 1,250.00 جنيه. رقم العملية 123456789")
        self.assertEqual((p["kind"], p["direction"], p["amount"], p["balance"], p["party"], p["ref"]),
                         ("ok", "in", 250.0, 1250.0, "01001234567", "123456789"))

    def test_arabic_indic_digits_and_fee(self):
        p = bot.parse("تم تحويل مبلغ ١٠٠٫٠٠ جنيه إلى 01112345678 رسوم 1.00 جنيه رصيدك الحالي ١١٤٩٫٠٠ جنيه")
        self.assertEqual((p["direction"], p["amount"], p["fee"], p["balance"]), ("out", 100.0, 1.0, 1149.0))

    def test_instapay_english_address(self):
        p = bot.parse("InstaPay: You received EGP 1,500.00 from ahmed@instapay. Balance: EGP 9,500.00")
        self.assertEqual((p["direction"], p["amount"], p["party"], p["balance"]), ("in", 1500.0, "ahmed@instapay", 9500.0))

    def test_failed_is_not_money(self):
        self.assertEqual(bot.parse("فشلت عملية تحويل مبلغ 100 جنيه لعدم كفاية الرصيد")["kind"], "failed")

    def test_promo_is_noise(self):
        self.assertIsNone(bot.parse("عرض خاص من فودافون كاش على الباقات خصم 20%"))

    def test_amount_without_direction_is_unclear(self):
        self.assertEqual(bot.parse("حصلت على تبرع جديد 75 جنيه من 01099999999")["kind"], "unclear")

    def test_otp_detected(self):
        for text in ("Your verification code is 482913", "كود التحقق 5521", "Your OTP is 1234", "الرقم السري الخاص بك 4455"):
            self.assertTrue(bot.OTP.search(bot.fold_ar(text).lower()), text)

    def test_rail_detection(self):
        self.assertEqual(bot.detect_rail("VF-Cash", "x"), "vf")
        self.assertEqual(bot.detect_rail("CIB", "InstaPay transfer"), "instapay")
        self.assertEqual(bot.detect_rail("CIB", "hello"), "other")

    def test_egyptian_bank_and_wallet_samples(self):
        # CIB / InstaPay incoming with ج.م. and masked account
        p = bot.parse("تم إضافة مبلغ 3,250.50 ج.م. إلى حسابك ****4321 عبر إنستاباي من ahmed.ali@instapay. الرصيد المتاح 12,500.00 ج.م. رقم مرجعي IPN998877")
        self.assertEqual((p["kind"], p["direction"], p["amount"], p["balance"], p["party"], p["ref"]),
                         ("ok", "in", 3250.5, 12500.0, "ahmed.ali@instapay", "IPN998877"))
        # Banque Misr / NBE outgoing with بمبلغ and masked party
        p = bot.parse("تم خصم بمبلغ 450 جم من حسابك إلى حساب ****1122 رسوم 5.00 جم الرصيد الحالي 1,545.00 جم Ref. No: BM123456")
        self.assertEqual((p["kind"], p["direction"], p["amount"], p["fee"], p["balance"], p["party"], p["ref"]),
                         ("ok", "out", 450.0, 5.0, 1545.0, "****1122", "BM123456"))
        # English bank debit with L.E. and Trx ID
        p = bot.parse("Your account XX9012 was debited with 800.00 L.E. Available balance: 4,200.00 EGP Trx ID: TRX445566")
        self.assertEqual((p["kind"], p["direction"], p["amount"], p["balance"], p["ref"]),
                         ("ok", "out", 800.0, 4200.0, "TRX445566"))
        # Refund / reversal treated as credit
        p = bot.parse("تم استرداد مبلغ 150.00 جنيه إلى محفظتك. رصيدك 650.00 جنيه")
        self.assertEqual((p["kind"], p["direction"], p["amount"], p["balance"]), ("ok", "in", 150.0, 650.0))

    def test_note_command_and_topic_routing(self):
        td = tempfile.mkdtemp(prefix="pi_note_")
        old_db, old_send = bot.DB_PATH, bot.send_one
        try:
            bot.DB_PATH = os.path.join(td, "test.sqlite3")
            db = bot.init_and_conn()
            bot.process(db, {"_id": 10, "number": "VF-Cash", "received": "2026-12-14 10:00:00",
                             "body": "تم استلام مبلغ 100.00 جنيه من 01001234567 رقم العملية 555666"})
            replies = []
            bot.send_one = lambda c, t, th=None: replies.append(t) and None
            bot.reply(db, "-1001", "/note", ["1", "Donor", "Campaign", "A"])
            self.assertTrue(any("Saved note on payment #1" in r for r in replies))
            self.assertEqual(db.execute("select note from events where id=1").fetchone()[0], "Donor Campaign A")
            db.close()
        finally:
            bot.DB_PATH, bot.send_one = old_db, old_send
            for f in os.listdir(td):
                os.remove(os.path.join(td, f))
            os.rmdir(td)

    def test_custom_rules_via_env(self):
        rules = json.dumps({"credit": ["تبرع جديد"], "ignore": ["عرض خاص"]}, ensure_ascii=False)
        run = lambda text: json.loads(subprocess.run(
            [sys.executable, os.path.join(ROOT, "src", "bot.py"), "--parse", text], capture_output=True, text=True,
            env={**os.environ, "PI_RULES_JSON": rules}).stdout)
        self.assertEqual(run("تبرع جديد 75 جنيه من 01099999999")["kind"], "ok")
        self.assertIsNone(run("عرض خاص تم استلام مبلغ 5 جنيه"))

    def test_per_chat_delivery_and_unparsed_excludes_noise(self):
        td = tempfile.mkdtemp(prefix="pi_unit_")
        old_db, old_chats, old_send = bot.DB_PATH, list(bot.CHATS), bot.send_one
        try:
            bot.DB_PATH = os.path.join(td, "test.sqlite3")
            bot.CHATS[:] = ["-1001", "-1002"]
            db = bot.init_and_conn()
            bot.process(db, {"_id": 1, "number": "VF-Cash", "received": "2026-12-14 10:00:00",
                             "body": "عرض خاص من فودافون كاش خصم 20%"})
            bot.process(db, {"_id": 2, "number": "VF-Cash", "received": "2026-12-14 10:05:00",
                             "body": "حصلت على تبرع جديد 75 جنيه من 01099999999"})
            bot.process(db, {"_id": 3, "number": "VF-Cash", "received": "2026-12-14 10:10:00",
                             "body": "تم استلام مبلغ 250.00 جنيه من 01001234567 رقم العملية 111222"})
            sent_calls = []
            fail_chats = {"-1002"}

            def fake_send(chat, text, thread=None):
                sent_calls.append((str(chat), text))
                if str(chat) in fail_chats:
                    return "403 Forbidden"
                return None

            bot.send_one = fake_send
            self.assertFalse(bot.flush(db))
            row = db.execute("select sent, delivered from sms_raw where id=2").fetchone()
            self.assertEqual(row[0], 0)
            self.assertIn("-1001", json.loads(row[1]))

            # On retry after -1002 recovers, -1001 must not be messaged again for row 2
            fail_chats.clear()
            calls_before = len(sent_calls)
            self.assertTrue(bot.flush(db))
            retried = sent_calls[calls_before:]
            self.assertEqual([c for c, _ in retried if "75.00" in _ or "تبرع جديد" in _], ["-1002"])
            self.assertEqual(db.execute("select sent, delivered from sms_raw where id=2").fetchone(), (1, ""))

            # /unparsed must exclude noise (id=1) and include unclear message (id=2)
            bot.reply(db, "-1001", "/unparsed", [])
            unparsed_msgs = [t for c, t in sent_calls if c == "-1001" and "تبرع جديد" in t and "خصم 20%" not in t]
            self.assertTrue(any("تبرع جديد" in m and "خصم 20%" not in m for m in unparsed_msgs[-1:]))
            db.close()
        finally:
            bot.DB_PATH, bot.CHATS[:], bot.send_one = old_db, old_chats, old_send
            bot.PROBLEMS.clear()
            for f in os.listdir(td):
                os.remove(os.path.join(td, f))
            os.rmdir(td)


if __name__ == "__main__":
    unittest.main(verbosity=2)
