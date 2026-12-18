#!/data/data/com.termux/files/usr/bin/bash
# Payment Inbox installer for Termux.
# Run it once:   bash payment-inbox-install.sh
# Run it again any time to update. Your settings, rules and data are kept.
set -e
APP="${PI_HOME:-$HOME/payment-inbox}"
NO_PKG=0; NO_START=0
for a in "$@"; do
  case "$a" in --no-pkg) NO_PKG=1;; --no-start) NO_START=1;; esac
done
say() { printf '\n==> %s\n' "$*"; }

say "1/5 Installing packages"
if [ "$NO_PKG" = 0 ] && command -v pkg >/dev/null 2>&1; then
  pkg update -y
  pkg install -y python termux-api termux-tools
fi
PY="$(command -v python3 || command -v python || true)"
[ -n "$PY" ] || { echo "Python is missing. In Termux run: pkg install python"; exit 1; }

say "2/5 Stopping any running version"
kill_in_app() {   # kill processes started from the app folder whose command line contains $1
  for d in /proc/[0-9]*; do
    p="${d#/proc/}"; [ "$p" = "$$" ] && continue
    c="$(tr '\0' ' ' < "$d/cmdline" 2>/dev/null || true)"
    case "$c" in *"$1"*) [ "$(readlink "$d/cwd" 2>/dev/null || true)" = "$APP" ] && kill "$p" 2>/dev/null || true;; esac
  done
}
kill_in_app "payment-inbox.sh"; kill_in_app "manager.py"; sleep 1; kill_in_app "bot.py"; sleep 1

say "3/5 Writing program files to $APP"
mkdir -p "$APP"
cat > "$APP/i18n.py" <<'__PI_I18N_PY__'
"""Bilingual strings (English & Arabic) and formatting helpers for Payment Inbox."""
from datetime import datetime

T = {
    "en": {
        "in": "Money received", "out": "Money sent", "failed": "Transaction failed",
        "unclear": "Message not recognised", "from": "From", "to": "To", "bal": "Balance",
        "fee": "Fee", "ref": "Ref", "cur": "EGP", "vf": "Vodafone Cash", "instapay": "InstaPay",
        "other": "Bank", "today": "Today", "days": "Last {n} days", "in_s": "Received",
        "out_s": "Sent", "recv_today": "Received today", "sent_today": "Sent today",
        "cat": "Category", "note": "Note",
    },
    "ar": {
        "in": "تم استلام مبلغ", "out": "تم تحويل مبلغ", "failed": "عملية غير ناجحة",
        "unclear": "رسالة غير معروفة", "from": "من", "to": "إلى", "bal": "الرصيد",
        "fee": "الرسوم", "ref": "المرجع", "cur": "جنيه", "vf": "فودافون كاش",
        "instapay": "إنستاباي", "other": "البنك", "today": "اليوم", "days": "آخر {n} يوم",
        "in_s": "مستلم", "out_s": "محوَّل", "recv_today": "المستلم اليوم", "sent_today": "المحوَّل اليوم",
        "cat": "التصنيف", "note": "ملاحظة",
    },
}

M = {
    "en": {
        "help": ("<b>Payment Inbox · commands</b>\n/today · today's totals\n/summary 30 · last 30 days\n"
                 "/last 10 · latest payments\n/balance · balances seen in SMS\n"
                 "/reconcile vf 1250.50 · check a real balance (vf, instapay, other)\n"
                 "/note 12 Donor Ahmed · add a note to payment #12\n"
                 "/unparsed · messages the bot could not read\n/export · CSV of all payments\n"
                 "/backup · copy of the database\n/status · health of the bot"),
        "started": "✅ <b>Payment Inbox</b> is online.",
        "first_note": "\nExisting SMS were skipped. Set BACKFILL=1 to import them.",
        "no_pay": "No payments yet.", "no_pay_period": "No payments in this period.",
        "no_bal": "No balance seen in any SMS yet.",
        "confirmed_bal": "✅ Last confirmed {rail}: <b>{amt}</b>",
        "all_parsed": "Every message was understood.",
        "unknown": "Unknown command. Send /help",
        "rec_usage": "Usage: /reconcile vf 1250.50  (rails: vf, instapay, other)",
        "rec_nan": "The amount must be a number.",
        "rec_base": ("Starting balance for {rail} set to {amt}. {n} earlier payments counted as already "
                     "included. Send the balance again later to check new payments."),
        "rec_ok": "✅ Balance matches ({amt}). {n} payments confirmed.",
        "rec_drift": ("❌ Difference {diff}: the wallet shows {posted}, the SMS ledger expects {exp} "
                      "({n} unconfirmed). A message was missed, repeated or is late. Check /unparsed, "
                      "wait a minute and send the balance again. Nothing was confirmed."),
        "note_usage": "Usage: /note 12 your note text",
        "note_saved": "✅ Saved note on payment #{id}.",
        "note_missing": "Payment #{id} was not found.",
        "gap": "⚠️ A message may be missing on {rail}: balance {bal}, expected {exp} after the previous SMS.",
        "p_send": "Cannot post to the group: {err}. Check that the bot is still a member.",
        "p_net": "Telegram has been unreachable for 30 minutes. Messages are queued and will be sent.",
        "p_sms": "Cannot read SMS: {err}. Check the SMS permission of Termux:API.",
        "s_net": "Telegram is reachable again.", "s_send": "Posting to the group works again.",
        "s_sms": "SMS reading works again.",
        "status": ("<b>Bot status</b>\nLast good SMS read: {last_ok}\nRead errors in a row: {errors} {last_error}\n"
                   "Waiting to send: {waiting}\nPayments stored: {stored}\nIgnored promos: {noise}\n"
                   "Duplicates dropped: {dups}\nHidden security codes: {hidden}\nOpen problems: {problems}\n"
                   "Uptime: {up} min · v{ver}"),
        "none": "none", "never": "never",
        "report": "📊 <b>{title}</b> · {day}",
    },
    "ar": {
        "help": ("<b>صندوق المدفوعات · الأوامر</b>\n/today · إجمالي اليوم\n/summary 30 · إجمالي آخر 30 يوم\n"
                 "/last 10 · آخر العمليات\n/balance · الأرصدة الظاهرة في الرسائل\n"
                 "/reconcile vf 1250.50 · مطابقة الرصيد الفعلي (vf أو instapay أو other)\n"
                 "/note 12 تبرع أحمد · إضافة ملاحظة للعملية رقم 12\n"
                 "/unparsed · رسائل لم يفهمها البوت\n/export · ملف CSV بكل العمليات\n"
                 "/backup · نسخة احتياطية من قاعدة البيانات\n/status · حالة البوت"),
        "started": "✅ <b>صندوق المدفوعات</b> يعمل الآن.",
        "first_note": "\nتم تجاهل الرسائل القديمة. فعّل BACKFILL=1 لاستيرادها.",
        "no_pay": "لا توجد عمليات بعد.", "no_pay_period": "لا توجد عمليات في هذه الفترة.",
        "no_bal": "لم يظهر رصيد في أي رسالة بعد.",
        "confirmed_bal": "✅ آخر رصيد مؤكد {rail}: <b>{amt}</b>",
        "all_parsed": "تم فهم جميع الرسائل.",
        "unknown": "أمر غير معروف. أرسل /help",
        "rec_usage": "الاستخدام: /reconcile vf 1250.50  (القنوات: vf أو instapay أو other)",
        "rec_nan": "يجب أن يكون المبلغ رقمًا.",
        "rec_base": ("تم تحديد رصيد البداية لـ {rail} بمبلغ {amt}. تم اعتبار {n} عملية سابقة محسوبة. "
                     "أرسل الرصيد مرة أخرى لاحقًا لمطابقة العمليات الجديدة."),
        "rec_ok": "✅ الرصيد مطابق ({amt}). تم تأكيد {n} عملية.",
        "rec_drift": ("❌ يوجد فرق {diff}: الرصيد الفعلي {posted} والمتوقع من الرسائل {exp} "
                      "({n} عملية غير مؤكدة). ربما فاتت رسالة أو تكررت أو تأخرت. راجع /unparsed وانتظر دقيقة "
                      "ثم أرسل الرصيد مرة أخرى. لم يتم تأكيد أي عملية."),
        "note_usage": "الاستخدام: /note 12 نص الملاحظة",
        "note_saved": "✅ تم حفظ الملاحظة للعملية رقم {id}.",
        "note_missing": "العملية رقم {id} غير موجودة.",
        "gap": "⚠️ ربما فاتت رسالة في {rail}: الرصيد {bal} والمتوقع {exp} بعد الرسالة السابقة.",
        "p_send": "تعذر النشر في المجموعة: {err}. تأكد أن البوت ما زال عضوًا.",
        "p_net": "تلغرام غير متاح منذ 30 دقيقة. الرسائل محفوظة وستُرسل لاحقًا.",
        "p_sms": "تعذر قراءة الرسائل: {err}. تحقق من صلاحية الرسائل لتطبيق Termux:API.",
        "s_net": "تلغرام متاح مرة أخرى.", "s_send": "النشر في المجموعة يعمل مرة أخرى.",
        "s_sms": "قراءة الرسائل تعمل مرة أخرى.",
        "status": ("<b>حالة البوت</b>\nآخر قراءة ناجحة: {last_ok}\nأخطاء متتالية: {errors} {last_error}\n"
                   "بانتظار الإرسال: {waiting}\nعدد العمليات: {stored}\nإعلانات متجاهلة: {noise}\n"
                   "رسائل مكررة: {dups}\nرموز أمان مخفية: {hidden}\nمشاكل حالية: {problems}\n"
                   "مدة التشغيل: {up} دقيقة · v{ver}"),
        "none": "لا يوجد", "never": "أبدًا",
        "report": "📊 <b>{title}</b> · {day}",
    },
}


def tr(lang, k):
    return T[lang][k]


def ms(lang, k, **kw):
    return M[lang][k].format(**kw) if kw else M[lang][k]


def money(x):
    return f"{x:,.2f}"


def fmt_time(lang, recv):
    try:
        d = datetime.strptime(recv[:19], "%Y-%m-%d %H:%M:%S")
        return d.strftime("%d %b %Y · %H:%M") if lang == "en" else d.strftime("%Y-%m-%d · %H:%M")
    except ValueError:
        return recv[:16]


def rail_name(lang, rail, sender=""):
    if rail == "other" and sender:
        return sender
    return T[lang].get(rail) or rail
__PI_I18N_PY__
cat > "$APP/sms_parser.py" <<'__PI_PARSER_PY__'
"""SMS parser and rail detector for Payment Inbox (pure stdlib, cross-platform)."""
import json
import os
import re

HERE = os.path.dirname(os.path.abspath(__file__))
RULES_FILE = os.path.join(HERE, "rules.json")

DIGITS = str.maketrans("٠١٢٣٤٥٦٧٨٩٫٬،", "0123456789.,,")
STRIP = {ord(c): None for c in "\u200e\u200f\u202a\u202b\u202c\u202d\u202e\u2066\u2067\u2068\u2069\u061c\u0640"}
STRIP.update({c: None for c in range(0x64B, 0x653)})        # Arabic diacritics
AR_MAP = str.maketrans("أإآىة", "ااايه")                      # fold letter variants

NUM = r"(\d{1,3}(?:,\d{3})+(?:\.\d+)?|\d+(?:\.\d+)?)"

DEFAULT_RULES = {
    "credit": [
        "تم استلام", "استلمت", "استلام مبلغ", "received", "credited", "تم إضافة", "تم اضافة",
        "إيداع", "ايداع", "deposit", "وصلك", "إلى حسابك", "الى حسابك", "تم تحويل لحسابك",
        "تحويل وارد", "استرداد", "مرتجع", "refund", "reversed back", "credited to your",
    ],
    "debit": [
        "تم تحويل", "تحويل مبلغ", "تم سحب", "سحب مبلغ", "تم دفع", "دفع مبلغ", "تم خصم", "خصم مبلغ",
        "sent", "debited", "withdraw", "withdrawn", "paid", "purchase", "payment of",
        "تحويل صادر", "مدفوعات", "سداد", "charged",
    ],
    "fail": [
        "فشل", "فشلت", "رفض", "مرفوض", "غير ناجحة", "غير كاف", "failed", "declined", "rejected",
        "unsuccessful", "insufficient", "cancelled", "canceled", "تم الغاء", "ملغاة", "لم تتم",
    ],
    "ignore": [
        "عرض خاص", "خصم %", "اشترك", "اكسب", "مسابقة", "كود خصم", "promo", "offer",
    ],
    "otp": [
        "verification", "passcode", "password", "pin", "onetime", "رمز سري", "رمز المرور",
        "رمز الدخول", "رمز التفعيل", "كود التفعيل", "كود الدخول", "كلمة السر", "كلمة المرور",
        "الرقم السري", "كود التأكيد", "رمز التأكيد",
    ],
    "amount_words": ["مبلغ", "بمبلغ", "قيمة", "بقيمة", "amount", "amt", "EGP", "LE", "L.E"],
    "currency_words": ["جنيه مصري", "جنيه", "جنية", "ج.م.", "ج.م", "جم", "EGP", "LE", "L.E."],
    "balance_words": ["رصيدك الحالي", "الرصيد الحالي", "رصيدك", "رصيد متاح", "الرصيد المتاح", "الرصيد", "رصيد", "available balance", "balance", "bal"],
    "fee_words": ["رسوم", "مصاريف", "عمولة", "تكلفة", "fee", "fees", "commission"],
    "ref_words": ["رقم العملية", "رقم المرجع", "الرقم المرجعي", "رقم مرجعي", "مرجع", "reference", "ref no", "ref. no", "ref number", "trx id", "transaction id", "ref"],
    "party_words": ["من حساب", "من محفظة", "من عميل", "إلى حساب", "الى حساب", "إلى محفظة", "الى محفظة", "من", "الى", "إلى", "from", "to"],
}

CORE_OTP = ["otp", "one-time", "one time", "verification code", "رمز التحقق", "كود التحقق"]  # always on

BANK_PRESETS = [
    {"id": "vf", "name_en": "Vodafone Cash", "name_ar": "فودافون كاش",
     "senders": ["VF-Cash", "Vodafone"], "keywords": ["vodafone cash", "فودافون كاش"]},
    {"id": "instapay", "name_en": "InstaPay", "name_ar": "إنستاباي",
     "senders": ["InstaPay"], "keywords": ["instapay", "إنستاباي", "انستاباي", "IPN"]},
    {"id": "cib", "name_en": "CIB Egypt", "name_ar": "البنك التجاري الدولي CIB",
     "senders": ["CIB", "CIB-EGYPT"], "keywords": ["CIB"]},
    {"id": "nbe", "name_en": "National Bank of Egypt (NBE)", "name_ar": "البنك الأهلي المصري",
     "senders": ["NBE", "AlAhly", "NBE-SMS"], "keywords": ["الأهلي", "AlAhly", "NBE"]},
    {"id": "banquemisr", "name_en": "Banque Misr", "name_ar": "بنك مصر",
     "senders": ["BanqueMisr", "BM", "BM-Alerts"], "keywords": ["بنك مصر", "Banque Misr"]},
    {"id": "qnb", "name_en": "QNB Egypt", "name_ar": "بنك QNB مصر",
     "senders": ["QNB", "QNBEgypt"], "keywords": ["QNB"]},
    {"id": "alex", "name_en": "ALEXBANK", "name_ar": "بنك الإسكندرية",
     "senders": ["ALEXBANK", "AlexBank"], "keywords": ["ALEXBANK", "الإسكندرية"]},
    {"id": "adib", "name_en": "ADIB Egypt", "name_ar": "مصرف أبوظبي الإسلامي",
     "senders": ["ADIB", "ADIB-Egypt"], "keywords": ["ADIB"]},
    {"id": "telda", "name_en": "Telda", "name_ar": "تيلدا",
     "senders": ["Telda"], "keywords": ["Telda", "تيلدا"]},
]


def norm(t):
    return t.translate(DIGITS)


def fold_ar(s):
    return norm(s).translate(STRIP).translate(AR_MAP)


def rx(p):
    return re.compile(fold_ar(p), re.I)


def num(s):
    return float(s.replace(",", ""))


def load_rules(rules_file=RULES_FILE):
    r = json.loads(json.dumps(DEFAULT_RULES))
    try:
        # PI_RULES_JSON lets the dashboard test unsaved rules without touching rules.json
        if os.environ.get("PI_RULES_JSON"):
            d = json.loads(os.environ["PI_RULES_JSON"])
        else:
            with open(rules_file, encoding="utf-8") as f:
                d = json.load(f)
        for k in r:
            if isinstance(d.get(k), list):
                r[k] = [str(x).strip() for x in d[k] if str(x).strip()]
    except (OSError, ValueError):
        pass
    return r


def alt(rules, key):
    """Regex alternation of the literal words of a rule, longest first (falls back to defaults)."""
    lst = rules.get(key) or DEFAULT_RULES[key]
    return "|".join(re.escape(fold_ar(w)) for w in sorted(set(lst), key=len, reverse=True))


def words(lst):
    lst = [w for w in lst if w.strip()]
    if not lst:
        return re.compile(r"(?!x)x")
    a = "|".join(re.escape(fold_ar(w).lower()) for w in sorted(set(lst), key=len, reverse=True))
    return re.compile(r"(?<![a-z])(?:" + a + r")(?![a-z])")


class CompiledParser:
    def __init__(self, rules):
        self.rules = rules
        self.CREDIT = words(rules["credit"])
        self.DEBIT = words(rules["debit"])
        self.FAIL = words(rules["fail"])
        self.IGNORE = words(rules["ignore"])
        self.OTP = words(CORE_OTP + rules["otp"])
        self.BAL_RE = rx(r"(?:" + alt(rules, "balance_words") + r")[^\d]{0,30}" + NUM)
        self.FEE_RE = rx(r"(?:" + alt(rules, "fee_words") + r")[^\d]{0,20}" + NUM)
        self.AMOUNT_RES = [
            rx(r"(?<!\w)(?:" + alt(rules, "amount_words") + r")(?!\w)\s*[:=]?\s*" + NUM),
            rx(NUM + r"\s*(?:" + alt(rules, "currency_words") + r")(?!\w)"),
        ]
        self.PARTY_RES = [
            rx(r"(?:" + alt(rules, "party_words") + r")\s*[:=]?\s*([A-Za-z0-9._-]+@[A-Za-z0-9.-]*[A-Za-z0-9])"),
            rx(r"(?:" + alt(rules, "party_words") + r")\s*[:=]?\s*(\+?\d{10,13})"),
            rx(r"(?:" + alt(rules, "party_words") + r")\s*[:=]?\s*((?:\*{2,6}|[Xx]{2,6})\d{3,4})"),
        ]
        self.REF_RE = rx(r"(?:" + alt(rules, "ref_words") + r")\s*[:#=.]?\s*([A-Za-z0-9-]{5,})")

    def parse(self, text):
        """Returns None for noise (promos), else a dict with kind ok / failed / unclear."""
        t = fold_ar(text)
        low = t.lower()
        if self.IGNORE.search(low):
            return None
        bal = fee = None
        m = self.BAL_RE.search(t)
        if m:
            bal = num(m.group(1))
            t = t[:m.start()] + " " + t[m.end():]
        m = self.FEE_RE.search(t)
        if m:
            fee = num(m.group(1))
            t = t[:m.start()] + " " + t[m.end():]
        amount = None
        for r in self.AMOUNT_RES:
            m = r.search(t)
            if m:
                amount = num(m.group(1))
                break
        direction = "in" if self.CREDIT.search(low) else "out" if self.DEBIT.search(low) else None
        if self.FAIL.search(low):
            kind = "failed"
        elif direction and amount is not None:
            kind = "ok"
        elif direction or amount is not None:
            kind = "unclear"
        else:
            return None
        party = None
        for r in self.PARTY_RES:
            m = r.search(t)
            if m:
                party = m.group(1)
                break
        rm = self.REF_RE.search(t)
        return {
            "kind": kind, "direction": direction, "amount": amount,
            "balance": bal, "fee": fee, "party": party,
            "ref": rm.group(1) if rm else None,
        }


def detect_rail(sender, body):
    s, b = sender.lower(), body.lower()
    if "vf" in s or "vodafone" in s:
        return "vf"
    if "instapay" in s or any(k in b for k in ("instapay", "إنستاباي", "انستاباي", "ipn")):
        return "instapay"
    if "فودافون" in b:
        return "vf"
    return "other"


RULES = load_rules()
_COMPILED = CompiledParser(RULES)
CREDIT = _COMPILED.CREDIT
DEBIT = _COMPILED.DEBIT
FAIL = _COMPILED.FAIL
IGNORE = _COMPILED.IGNORE
OTP = _COMPILED.OTP
BAL_RE = _COMPILED.BAL_RE
FEE_RE = _COMPILED.FEE_RE
AMOUNT_RES = _COMPILED.AMOUNT_RES
PARTY_RES = _COMPILED.PARTY_RES
REF_RE = _COMPILED.REF_RE


def parse(text):
    return _COMPILED.parse(text)
__PI_PARSER_PY__
cat > "$APP/db.py" <<'__PI_DB_PY__'
"""SQLite ledger schema, migrations, reconciliation, and export helpers."""
import csv
import os
import sqlite3

from i18n import money, ms, rail_name
from sms_parser import norm, num

SCHEMA = """
create table if not exists sms_raw(id integer primary key, h text unique, sender text,
  body text, received text, rail text, sent integer default 0, tg_text text, delivered text default '');
create table if not exists events(id integer primary key, raw_id integer unique, rail text,
  direction text, amount real, balance real, party text, ref text, received text,
  status text default 'provisional', fee real, category text default '', note text default '');
create table if not exists state(rail text primary key, baseline real);
create table if not exists meta(k text primary key, v text);
create index if not exists ev_rail on events(rail, status);
create index if not exists ev_ref on events(rail, ref);
"""

MIGRATIONS = [
    ("events", "fee", "alter table events add column fee real"),
    ("events", "category", "alter table events add column category text default ''"),
    ("events", "note", "alter table events add column note text default ''"),
    ("sms_raw", "delivered", "alter table sms_raw add column delivered text default ''"),
]


def conn(db_path):
    db = sqlite3.connect(db_path, timeout=30)
    db.execute("pragma journal_mode=wal")
    return db


def init_db(db):
    db.executescript(SCHEMA)
    cols = {}
    for table, col, sql in MIGRATIONS:
        if table not in cols:
            cols[table] = {r[1] for r in db.execute(f"pragma table_info({table})")}
        if col not in cols[table]:
            db.execute(sql)
    db.commit()


def meta_get(db, k, d=None):
    r = db.execute("select v from meta where k=?", (k,)).fetchone()
    return r[0] if r else d


def meta_set(db, k, v):
    db.execute("insert into meta(k,v) values(?,?) on conflict(k) do update set v=excluded.v",
               (k, str(v)))
    db.commit()


def day_total(db, direction, day, rail=None):
    if rail:
        return db.execute(
            "select coalesce(sum(amount),0), count(*) from events "
            "where direction=? and rail=? and substr(received,1,10)=? and status!='void'",
            (direction, rail, day)).fetchone()
    return db.execute(
        "select coalesce(sum(amount),0), count(*) from events "
        "where direction=? and substr(received,1,10)=? and status!='void'",
        (direction, day)).fetchone()


def gap_check(db, rail, p, lang):
    """If the SMS balance does not follow from the previous SMS balance, a message is missing."""
    if p["balance"] is None:
        return None
    r = db.execute("select balance from events where rail=? and balance is not null and status!='void' "
                   "order by received desc, id desc limit 1", (rail,)).fetchone()
    if not r:
        return None
    if p["direction"] == "in":
        exp = r[0] + p["amount"]
    else:
        exp = r[0] - p["amount"] - (p["fee"] or 0)
    if abs(exp - p["balance"]) > 0.01:
        return ms(lang, "gap", rail=rail_name(lang, rail), bal=money(p["balance"]), exp=money(exp))
    return None


def reconcile(db, args, lang):
    if len(args) != 2 or args[0].lower() not in ("vf", "instapay", "other"):
        return ms(lang, "rec_usage")
    rail = args[0].lower()
    try:
        posted = num(norm(args[1]))
    except ValueError:
        return ms(lang, "rec_nan")
    base = db.execute("select baseline from state where rail=?", (rail,)).fetchone()
    if base is None:
        n = db.execute("update events set status='old' where rail=? and status='provisional'",
                       (rail,)).rowcount
        db.execute("insert into state(rail,baseline) values(?,?)", (rail, posted))
        db.commit()
        return ms(lang, "rec_base", rail=rail, amt=money(posted), n=n)
    net, cnt = db.execute(
        "select coalesce(sum(case direction when 'in' then amount else -(amount+coalesce(fee,0)) end),0), "
        "count(*) from events where rail=? and status='provisional'", (rail,)).fetchone()
    expected = base[0] + net
    if abs(expected - posted) < 0.005:
        db.execute("update events set status='confirmed' where rail=? and status='provisional'", (rail,))
        db.execute("update state set baseline=? where rail=?", (posted, rail))
        db.commit()
        return ms(lang, "rec_ok", amt=money(posted), n=cnt)
    return ms(lang, "rec_drift", diff=money(posted - expected), posted=money(posted), exp=money(expected), n=cnt)


def export_csv(db, out_dir):
    path = os.path.join(out_dir, "export.csv")
    with open(path, "w", newline="", encoding="utf-8-sig") as f:
        w = csv.writer(f)
        w.writerow(["id", "received", "rail", "direction", "amount", "fee", "balance",
                    "party", "ref", "status", "category", "note"])
        w.writerows(db.execute("select id,received,rail,direction,amount,fee,balance,party,ref,status,category,note "
                               "from events order by received, id"))
    return path


def backup_db(db, out_dir):
    path = os.path.join(out_dir, "backup.sqlite3")
    if os.path.exists(path):
        os.remove(path)
    dst = sqlite3.connect(path)
    db.backup(dst)
    dst.close()
    return path
__PI_DB_PY__
cat > "$APP/telegram_api.py" <<'__PI_TELEGRAM_API_PY__'
"""Telegram Bot API client with flood control, migration handling, and topic fallback."""
from datetime import datetime
import hashlib
import html
import json
import os
import re
import threading
import time
import urllib.error
import urllib.parse
import urllib.request

from db import meta_get, meta_set


class TgError(Exception):
    def __init__(self, code, desc, params):
        super().__init__(f"{code} {desc}")
        self.code, self.desc, self.params = code, str(desc), params


def strip_tags(t):
    return html.unescape(re.sub(r"<[^>]+>", "", t))


class TelegramClient:
    def __init__(self, api_base, token, default_topic="", log_fn=print, db_factory=None):
        self.api_base = api_base
        self.token = token
        self.default_topic = default_topic
        self.log = log_fn
        self.db_factory = db_factory
        self.migrated = {}
        self.send_lock = threading.RLock()
        self.last_send = 0.0
        self.bot_user = ""

    def call(self, method, params=None, timeout=30):
        data = urllib.parse.urlencode(params or {}).encode()
        req = urllib.request.Request(f"{self.api_base}/bot{self.token}/{method}", data=data)
        try:
            with urllib.request.urlopen(req, timeout=timeout) as r:
                return json.load(r)
        except urllib.error.HTTPError as e:
            try:
                d = json.load(e)
            except Exception:
                d = {}
            raise TgError(e.code, d.get("description", e.reason), d.get("parameters") or {})

    def save_migration(self):
        if not self.db_factory:
            return
        d = self.db_factory()
        try:
            meta_set(d, "chat_map", json.dumps(self.migrated))
        finally:
            d.close()

    def send_one(self, chat, text, thread=None):
        """Send with throttling, flood-wait, group-migration and HTML fallback.
        thread: None = default_topic, "" = General, otherwise a topic id.
        Returns None on success, otherwise a short error string."""
        chat = str(self.migrated.get(str(chat), chat))
        thread = self.default_topic if thread is None else str(thread)
        plain = False
        with self.send_lock:
            gap = 1.5 - (time.time() - self.last_send)
            if gap > 0:
                time.sleep(gap)
            for _ in range(4):
                try:
                    params = {"chat_id": chat, "text": strip_tags(text) if plain else text,
                              "disable_web_page_preview": "true"}
                    if not plain:
                        params["parse_mode"] = "HTML"
                    if thread:
                        params["message_thread_id"] = thread
                    self.call("sendMessage", params, timeout=20)
                    self.last_send = time.time()
                    return None
                except TgError as e:
                    new = e.params.get("migrate_to_chat_id")
                    if new:
                        self.migrated[chat] = str(new)
                        self.save_migration()
                        self.log("group migrated", chat, "->", new)
                        chat = str(new)
                        continue
                    if e.code == 429:
                        time.sleep(min(int(e.params.get("retry_after", 5)), 60) + 1)
                        continue
                    if e.code == 400 and "parse" in e.desc.lower() and not plain:
                        plain = True
                        continue
                    if e.code == 400 and "thread not found" in e.desc.lower() and thread:
                        self.log("topic", thread, "not found: posting in General instead")
                        thread = ""
                        continue
                    return f"{e.code} {e.desc}"
                except Exception as e:
                    return f"network {type(e).__name__}"
        return "gave up after retries"

    def send_file(self, chat, path, name, thread=None):
        chat = str(self.migrated.get(str(chat), chat))
        thread = self.default_topic if thread is None else str(thread)
        with open(path, "rb") as f:
            file_bytes = f.read()
        for _ in range(4):
            b = "----pi" + hashlib.md5(os.urandom(8)).hexdigest()
            extra = (f"--{b}\r\nContent-Disposition: form-data; name=\"message_thread_id\"\r\n\r\n{thread}\r\n"
                     if thread else "")
            head = (f"--{b}\r\nContent-Disposition: form-data; name=\"chat_id\"\r\n\r\n{chat}\r\n" + extra +
                    f"--{b}\r\nContent-Disposition: form-data; name=\"document\"; filename=\"{name}\"\r\n"
                    f"Content-Type: application/octet-stream\r\n\r\n").encode()
            body = head + file_bytes + f"\r\n--{b}--\r\n".encode()
            req = urllib.request.Request(f"{self.api_base}/bot{self.token}/sendDocument", data=body,
                                         headers={"Content-Type": f"multipart/form-data; boundary={b}"})
            try:
                with urllib.request.urlopen(req, timeout=60) as r:
                    r.read()
                    return
            except urllib.error.HTTPError as e:
                try:
                    d = json.load(e)
                except Exception:
                    d = {}
                desc = str(d.get("description", e.reason))
                params = d.get("parameters") or {}
                new = params.get("migrate_to_chat_id")
                if new:
                    self.migrated[chat] = str(new)
                    self.save_migration()
                    self.log("group migrated", chat, "->", new)
                    chat = str(new)
                    continue
                if e.code == 429:
                    time.sleep(min(int(params.get("retry_after", 5)), 60) + 1)
                    continue
                if e.code == 400 and "thread not found" in desc.lower() and thread:
                    self.log("topic", thread, "not found: uploading to General instead")
                    thread = ""
                    continue
                raise TgError(e.code, desc, params)

    def setup_menu(self, lang):
        """Registers the command menu and learns the bot username (for /cmd@bot)."""
        try:
            self.bot_user = self.call("getMe").get("result", {}).get("username", "")
            desc = {
                "en": ["Totals for today", "Totals for the last N days", "Latest payments",
                       "Balances seen in SMS", "Check a real balance", "Add note to a payment",
                       "Messages not understood", "Bot health", "CSV of all payments",
                       "Database backup", "Show commands"],
                "ar": ["إجمالي اليوم", "إجمالي آخر عدة أيام", "آخر العمليات", "الأرصدة الظاهرة في الرسائل",
                       "مطابقة الرصيد الفعلي", "إضافة ملاحظة لعملية", "رسائل لم يفهمها البوت",
                       "حالة البوت", "ملف CSV بكل العمليات", "نسخة احتياطية", "عرض الأوامر"],
            }[lang]
            names = ["today", "summary", "last", "balance", "reconcile", "note",
                     "unparsed", "status", "export", "backup", "help"]
            self.call("setMyCommands", {"commands": json.dumps(
                [{"command": c, "description": d} for c, d in zip(names, desc)], ensure_ascii=False)})
        except Exception as ex:
            self.log("menu setup failed:", ex)

    def user_ok(self, cid, user, control):
        if control != "admins":
            return True
        try:
            r = self.call("getChatMember", {"chat_id": cid, "user_id": (user or {}).get("id", 0)})
            return r["result"]["status"] in ("creator", "administrator")
        except Exception:
            return False


def record_seen(db, u):
    """Remember every chat (and topic) the bot hears from, so the dashboard can offer them."""
    for k in ("message", "edited_message", "channel_post", "my_chat_member"):
        msg = u.get(k) or {}
        c = msg.get("chat")
        if not c:
            continue
        seen = json.loads(meta_get(db, "seen_chats", "{}"))
        e = seen.setdefault(str(c["id"]), {"type": c.get("type"), "topics": {}})
        e["title"] = c.get("title") or c.get("username") or c.get("first_name") or ""
        if msg.get("is_topic_message") and msg.get("message_thread_id"):
            tid = str(msg["message_thread_id"])
            name = (((msg.get("reply_to_message") or {}).get("forum_topic_created")) or
                    (msg.get("forum_topic_created")) or {}).get("name")
            e["topics"][tid] = name or e["topics"].get(tid, "")
        e["seen"] = datetime.now().strftime("%F %T")
        meta_set(db, "seen_chats", json.dumps(seen, ensure_ascii=False))
__PI_TELEGRAM_API_PY__
cat > "$APP/bot.py" <<'__PI_BOT_PY__'
#!/usr/bin/env python3
"""payment-inbox engine for Termux (everything happens in one Telegram group).

Reads Vodafone Cash / InstaPay / bank SMS with termux-sms-list and posts one clean card per
payment to the group. The same group controls the bot with commands and receives alerts,
daily reports and backups. Nothing is private and nothing is masked. Standard library only.
"""
import atexit
try:
    import fcntl
except ImportError:
    fcntl = None
import hashlib
import html
import json
import logging
import os
import re
import subprocess
import sys
import threading
import time
import urllib.request
from datetime import datetime, timedelta
from logging.handlers import RotatingFileHandler

import db as db_mod
import i18n
import sms_parser as parser_mod
from telegram_api import TelegramClient, TgError, record_seen, strip_tags

HERE = os.path.dirname(os.path.abspath(__file__))
VERSION = "1.0.0"

# Re-export parser & db symbols for CLI callers and tests
DIGITS = parser_mod.DIGITS
STRIP = parser_mod.STRIP
AR_MAP = parser_mod.AR_MAP
NUM = parser_mod.NUM
DEFAULT_RULES = parser_mod.DEFAULT_RULES
CORE_OTP = parser_mod.CORE_OTP
BANK_PRESETS = parser_mod.BANK_PRESETS
RULES = parser_mod.RULES
OTP = parser_mod.OTP
SCHEMA = db_mod.SCHEMA
T = i18n.T
M = i18n.M
norm = parser_mod.norm
fold_ar = parser_mod.fold_ar
num = parser_mod.num
parse = parser_mod.parse
detect_rail = parser_mod.detect_rail


def load_env():
    p = os.path.join(HERE, ".env")
    if os.path.exists(p):
        with open(p, encoding="utf-8") as f:
            for line in f:
                line = line.strip()
                if line and not line.startswith("#") and "=" in line:
                    k, v = line.split("=", 1)
                    os.environ[k.strip()] = v.strip().strip("'\"")


load_env()


def env_list(name, default=""):
    return [x.strip() for x in os.environ.get(name, default).split(",") if x.strip()]


def env_int(name, default):
    try:
        return int(os.environ.get(name, default))
    except ValueError:
        return default


TOKEN = os.environ.get("BOT_TOKEN", "").strip()
CHATS = env_list("CHAT_ID")
TOPIC = os.environ.get("TOPIC_ID", "").strip()
TOPIC_IN = os.environ.get("TOPIC_IN_ID", "").strip()
TOPIC_OUT = os.environ.get("TOPIC_OUT_ID", "").strip()
TOPIC_ALERT = os.environ.get("TOPIC_ALERT_ID", "").strip()
CONTROL = os.environ.get("CONTROL", "members")
SENDERS = [s.lower() for s in env_list("SENDERS", "VF-Cash,Vodafone,InstaPay")]
KEYWORDS = [s.lower() for s in env_list(
    "KEYWORDS", "instapay,إنستاباي,انستاباي,vodafone cash,فودافون كاش")]
LANG = "ar" if os.environ.get("LANGUAGE", "en").lower().startswith("ar") else "en"
SHOW_RAW = os.environ.get("SHOW_RAW", "0") == "1"
SHOW_BALANCE = os.environ.get("SHOW_BALANCE", "1") == "1"
SHOW_FEE = os.environ.get("SHOW_FEE", "1") == "1"
SHOW_REF = os.environ.get("SHOW_REF", "1") == "1"
TODAY_TOTAL = os.environ.get("TODAY_TOTAL", "1") == "1"
TODAY_SCOPE = "rail" if os.environ.get("TODAY_SCOPE", "all") == "rail" else "all"
DAILY_REPORT = os.environ.get("DAILY_REPORT", "").strip()
AUTO_BACKUP = os.environ.get("AUTO_BACKUP", "off").strip().lower()
NOTIFY_START = os.environ.get("NOTIFY_START", "1") == "1"
POLL = max(5, env_int("POLL_SECONDS", 15))
BACKFILL = os.environ.get("BACKFILL", "0") == "1"
HEALTHCHECK_URL = os.environ.get("HEALTHCHECK_URL", "").strip()
TG_API = os.environ.get("TG_API", "https://api.telegram.org")
DB_PATH = os.environ.get("DB_PATH", os.path.join(HERE, "payment_inbox.sqlite3"))

# ---------------------------------------------------------------- logging
logger = logging.getLogger("pi")
logger.setLevel(logging.INFO)
if not logger.handlers:
    _fh = RotatingFileHandler(os.path.join(HERE, "bot.log"), maxBytes=300_000, backupCount=2,
                              encoding="utf-8", delay=True)
    _fh.setFormatter(logging.Formatter("%(asctime)s %(message)s"))
    logger.addHandler(_fh)
    logger.addHandler(logging.StreamHandler())


def log(*a):
    logger.info(" ".join(str(x) for x in a))


def tr(k):
    return i18n.tr(LANG, k)


def ms(k, **kw):
    return i18n.ms(LANG, k, **kw)


def money(x):
    return i18n.money(x)


def fmt_time(recv):
    return i18n.fmt_time(LANG, recv)


def rail_name(rail, sender=""):
    return i18n.rail_name(LANG, rail, sender)


def conn():
    return db_mod.conn(DB_PATH)


def init_db(db):
    db_mod.init_db(db)
    if "topic_kind" not in {r[1] for r in db.execute("pragma table_info(sms_raw)")}:
        db.execute("alter table sms_raw add column topic_kind text default ''")
        db.commit()


def meta_get(db, k, d=None):
    return db_mod.meta_get(db, k, d)


def meta_set(db, k, v):
    return db_mod.meta_set(db, k, v)


def day_total(db, direction, day, rail=None):
    return db_mod.day_total(db, direction, day, rail)


def gap_check(db, rail, p):
    return db_mod.gap_check(db, rail, p, LANG)


def reconcile(db, args):
    return db_mod.reconcile(db, args, LANG)


def export_csv(db):
    return db_mod.export_csv(db, HERE)


def backup_db(db):
    return db_mod.backup_db(db, HERE)


# --------------------------------------------------------------- telegram
_TG = TelegramClient(TG_API, TOKEN, TOPIC, log_fn=log, db_factory=conn)
MIGRATED = _TG.migrated


def tg(method, params=None, timeout=30):
    _TG.api_base, _TG.token, _TG.default_topic = TG_API, TOKEN, TOPIC
    return _TG.call(method, params, timeout)


def resolve_topic(kind=""):
    if kind == "in" and TOPIC_IN:
        return TOPIC_IN
    if kind == "out" and TOPIC_OUT:
        return TOPIC_OUT
    if kind == "alert" and TOPIC_ALERT:
        return TOPIC_ALERT
    return TOPIC


def send_one(chat, text, thread=None):
    _TG.api_base, _TG.token, _TG.default_topic = TG_API, TOKEN, TOPIC
    return _TG.send_one(chat, text, thread)


def send_all(text, thread=None):
    return [send_one(c, text, thread) for c in CHATS]


def send_file(chat, path, name, thread=None):
    _TG.api_base, _TG.token, _TG.default_topic = TG_API, TOKEN, TOPIC
    return _TG.send_file(chat, path, name, thread)


PROBLEMS = set()


def problem(key, text):
    """Tell the group once about a problem (not again until it is solved)."""
    if key not in PROBLEMS:
        PROBLEMS.add(key)
        log("problem:", key, text)
        send_all("⚠️ " + html.escape(text), resolve_topic("alert"))


def solved(key, text):
    if key in PROBLEMS:
        PROBLEMS.discard(key)
        send_all("✅ " + html.escape(text), resolve_topic("alert"))


LINE = "━━━━━━━━━━━━━━"


def card(rail, sender, recv, p, body, today=None, warn=None):
    """One message per payment. today = (total, count) for the day of this payment."""
    e = html.escape
    name = e(rail_name(rail, sender) or "SMS")
    cur = tr("cur")
    when = fmt_time(recv)
    raw = f"<code>{e(body[:1500])}</code>"
    kind = p["kind"]
    if kind == "ok":
        inc = p["direction"] == "in"
        lines = [f"{'📥' if inc else '📤'} <b>{tr('in' if inc else 'out')}</b> · {name}", LINE,
                 f"💰 <b>{'+' if inc else '−'}{money(p['amount'])} {cur}</b>"]
        if p["party"]:
            lines.append(f"👤 {tr('from' if inc else 'to')}: {e(p['party'])}")
        if SHOW_BALANCE and p["balance"] is not None:
            lines.append(f"🏦 {tr('bal')}: {money(p['balance'])} {cur}")
        if SHOW_FEE and p["fee"]:
            lines.append(f"🧾 {tr('fee')}: {money(p['fee'])} {cur}")
        if SHOW_REF and p["ref"]:
            lines.append(f"🔖 {tr('ref')}: <code>{e(p['ref'])}</code>")
        if today:
            lines.append(f"📊 {tr('recv_today' if inc else 'sent_today')}: {money(today[0])} {cur} ({today[1]})")
        lines.append(f"🕒 {e(when)}")
        if SHOW_RAW:
            lines.append(raw)
    elif kind == "failed":
        lines = [f"⚠️ <b>{tr('failed')}</b> · {name}", LINE]
        if p["amount"] is not None:
            lines.append(f"💰 <b>{money(p['amount'])} {cur}</b>")
        lines.append(f"🕒 {e(when)}")
        lines.append(raw)
    else:
        lines = [f"📩 <b>{tr('unclear')}</b> · {name}", LINE, f"🕒 {e(when)}", raw]
    if warn:
        lines.append(e(warn))
    return "\n".join(lines)


# ------------------------------------------------------------- processing
def process(db, m, silent=False):
    sender = str(m.get("number") or m.get("sender") or "")
    body = (m.get("body") or "").replace("\x00", "")
    recv = str(m.get("received") or "")
    h = hashlib.sha256(f"{m.get('_id')}|{sender}|{recv}|{body}".encode()).hexdigest()
    if db.execute("select 1 from sms_raw where h=?", (h,)).fetchone():
        return

    def store(rail, sent=1, shown=None, topic_kind=""):
        cur = db.execute(
            "insert into sms_raw(h,sender,body,received,rail,sent,topic_kind) values(?,?,?,?,?,?,?)",
            (h, sender, shown if shown is not None else body, recv, rail, sent, topic_kind))
        return cur.lastrowid

    if OTP.search(fold_ar(body).lower()):
        store("skip", shown="[hidden: looks like a security code]")
        db.commit()
        return
    rail = detect_rail(sender, body)
    p = parse(body)
    if p is None:                                   # promo or chatter: keep, never forward
        store("noise")
        db.commit()
        return
    if p["kind"] == "ok" and p["ref"] and db.execute(
            "select 1 from events where rail=? and ref=?", (rail, p["ref"])).fetchone():
        store("dup")                                # same transaction delivered twice
        db.commit()
        return
    warn = gap_check(db, rail, p) if p["kind"] == "ok" and not silent else None
    t_kind = p["direction"] if p["kind"] == "ok" else "alert"
    rid = store(rail, 1 if silent else 0, topic_kind=t_kind)
    today = None
    if p["kind"] == "ok":
        db.execute("insert into events(raw_id,rail,direction,amount,balance,party,ref,received,status,fee) "
                   "values(?,?,?,?,?,?,?,?,?,?)",
                   (rid, rail, p["direction"], p["amount"], p["balance"], p["party"], p["ref"],
                    recv, "old" if silent else "provisional", p["fee"]))
        if TODAY_TOTAL:
            today = day_total(db, p["direction"], recv[:10], rail if TODAY_SCOPE == "rail" else None)
    db.execute("update sms_raw set tg_text=? where id=?",
               (card(rail, sender, recv, p, body, today, warn), rid))
    db.commit()


def flush(db):
    """Deliver everything not yet delivered. Tracks per-chat delivery so partial failures retry only missing chats."""
    if not CHATS:
        return True
    rows = db.execute(
        "select id, tg_text, coalesce(delivered,''), coalesce(topic_kind,'') "
        "from sms_raw where sent=0 order by id").fetchall()
    for rid, text, delivered_raw, t_kind in rows:
        try:
            done = set(json.loads(delivered_raw)) if delivered_raw else set()
        except ValueError:
            done = set()
        thread = resolve_topic(t_kind)
        errs = []
        for c in CHATS:
            cid = str(c)
            target = str(MIGRATED.get(cid, cid))
            if cid in done or target in done:
                continue
            err = send_one(cid, text, thread)
            if err is None:
                done.add(cid)
                done.add(str(MIGRATED.get(cid, cid)))
                db.execute("update sms_raw set delivered=? where id=?",
                           (json.dumps(sorted(done)), rid))
                db.commit()
            else:
                errs.append(err)
        if errs:
            err = errs[0]
            if err.startswith("network"):
                since = STATE.setdefault("net_since", time.time())
                if time.time() - since > 1800:
                    problem("net", ms("p_net"))
            else:
                problem("send", ms("p_send", err=err))
            return False
        STATE.pop("net_since", None)
        solved("net", ms("s_net"))
        solved("send", ms("s_send"))
        db.execute("update sms_raw set sent=1, delivered='' where id=?", (rid,))
        db.commit()
    return True


def relevant(m):
    s = str(m.get("number") or m.get("sender") or "").lower()
    b = (m.get("body") or "").lower()
    return any(x in s for x in SENDERS) or any(k in b for k in KEYWORDS)


def read_sms(limit):
    p = subprocess.run(["termux-sms-list", "-l", str(limit), "-t", "inbox"],
                       capture_output=True, text=True, timeout=45)
    if p.returncode != 0 or not p.stdout.strip():
        raise RuntimeError((p.stderr or "no output from termux-sms-list (SMS permission?)").strip()[:200])
    return json.loads(p.stdout)


# --------------------------------------------------------------- reports
STATE = {"last_ok": None, "errors": 0, "last_error": "", "started": time.time()}
PID_FILE = os.path.join(HERE, "bot.pid")


def heartbeat(db, mode):
    """The dashboard reads this to show whether the bot is alive and healthy."""
    try:
        meta_set(db, "hb", json.dumps({"t": time.time(), "mode": mode, "last_ok": STATE["last_ok"],
                                       "errors": STATE["errors"], "last_error": STATE["last_error"],
                                       "problems": sorted(PROBLEMS), "started": STATE["started"],
                                       "pid": os.getpid()}))
    except Exception as ex:
        log("heartbeat failed:", ex)


def summary_text(db, days):
    since = (datetime.now() - timedelta(days=days - 1)).strftime("%Y-%m-%d")
    agg = {}
    for rail, d, n, s in db.execute(
            "select rail,direction,count(*),sum(amount) from events where substr(received,1,10)>=? and status!='void' "
            "group by rail,direction order by rail", (since,)):
        agg.setdefault(rail, {})[d] = (n, s)
    parts = []
    for rail, v in agg.items():
        i, o = v.get("in", (0, 0)), v.get("out", (0, 0))
        lines = [f"<b>{html.escape(rail_name(rail))}</b>"]
        if i[0]:
            lines.append(f"📥 {tr('in_s')}: +{money(i[1])} ({i[0]})")
        if o[0]:
            lines.append(f"📤 {tr('out_s')}: −{money(o[1])} ({o[0]})")
        parts.append("\n".join(lines))
    return "\n\n".join(parts)


def balances_text(db):
    rows = db.execute("select rail,balance,received from events where id in "
                      "(select max(id) from events where balance is not null and status!='void' group by rail)").fetchall()
    return "\n".join(f"🏦 {html.escape(rail_name(r))}: <b>{money(b)} {tr('cur')}</b> "
                     f"<i>({html.escape(fmt_time(t))})</i>" for r, b, t in rows)


def report_text(db):
    today = datetime.now().strftime("%F")
    body = summary_text(db, 1)
    if not body:
        return ""
    text = ms("report", title=html.escape(tr("today")), day=today) + f"\n{LINE}\n{body}"
    bal = balances_text(db)
    return text + ("\n\n" + bal if bal else "")


def maybe_daily(db):
    now = datetime.now()
    today = now.strftime("%F")
    if re.fullmatch(r"\d\d:\d\d", DAILY_REPORT):
        if now.strftime("%H:%M") >= DAILY_REPORT and meta_get(db, "last_report") != today:
            meta_set(db, "last_report", today)
            text = report_text(db)
            if text:
                send_all(text)
    if AUTO_BACKUP in ("daily", "weekly") and CHATS:
        last_bk = meta_get(db, "last_auto_backup", "")
        due = (last_bk != today) if AUTO_BACKUP == "daily" else (
            not last_bk or (now - datetime.strptime(last_bk, "%Y-%m-%d")).days >= 7)
        if due and (not re.fullmatch(r"\d\d:\d\d", DAILY_REPORT) or now.strftime("%H:%M") >= DAILY_REPORT):
            path = backup_db(db)
            try:
                send_file(CHATS[0], path, f"payment_inbox_{today}.sqlite3", resolve_topic("alert"))
                meta_set(db, "last_auto_backup", today)
            except Exception as ex:
                log("auto backup failed:", ex)
            finally:
                if os.path.exists(path):
                    os.remove(path)


# --------------------------------------------------------------- commands
KNOWN = {"/start", "/help", "/today", "/summary", "/last", "/balance", "/reconcile",
         "/note", "/unparsed", "/status", "/export", "/backup"}
STATUS_ICON = {"confirmed": "✅", "provisional": "⏳", "old": "▫️", "void": "✖️"}


def reply(db, cid, cmd, args, thread=""):
    e = html.escape
    n = int(args[0]) if args and args[0].isdigit() else None
    if cmd in ("/start", "/help"):
        out = ms("help")
    elif cmd == "/today":
        out = ms("report", title=e(tr("today")), day=datetime.now().strftime("%F")) + \
            f"\n{LINE}\n" + (summary_text(db, 1) or ms("no_pay"))
    elif cmd == "/summary":
        d = max(1, min(n or 7, 365))
        out = ms("report", title=e(tr("days").format(n=d)), day="") + f"\n{LINE}\n" + \
            (summary_text(db, d) or ms("no_pay_period"))
    elif cmd == "/last":
        rows = db.execute("select id,received,rail,direction,amount,party,status,category from events "
                          "order by received desc, id desc limit ?", (min(n or 5, 20),)).fetchall()
        out = "\n".join(
            f"{STATUS_ICON.get(r[6], '')} #{r[0]} <code>{e(fmt_time(r[1]))}</code>\n"
            f"   {e(rail_name(r[2]))} <b>{'+' if r[3] == 'in' else '−'}{money(r[4])}</b> {e(r[5] or '')}"
            f"{' [' + e(r[7]) + ']' if r[7] else ''}"
            for r in rows) or ms("no_pay")
    elif cmd == "/balance":
        out = balances_text(db) or ms("no_bal")
        for r, b in db.execute("select rail,baseline from state").fetchall():
            out += "\n" + ms("confirmed_bal", rail=e(r), amt=money(b))
    elif cmd == "/reconcile":
        out = e(reconcile(db, args))
    elif cmd == "/note":
        if len(args) < 2 or not args[0].isdigit():
            out = ms("note_usage")
        else:
            pid = int(args[0])
            note_txt = " ".join(args[1:])[:200]
            cur = db.execute("update events set note=? where id=?", (note_txt, pid))
            db.commit()
            out = ms("note_saved", id=pid) if cur.rowcount else ms("note_missing", id=pid)
    elif cmd == "/unparsed":
        rows = db.execute("select received,sender,rail,body from sms_raw r where rail not in ('skip','dup','noise') and not "
                          "exists (select 1 from events x where x.raw_id=r.id) order by id desc limit 5").fetchall()
        out = "\n\n".join(f"<i>{e(fmt_time(t))} · {e(s)} · {r}</i>\n<code>{e(b[:300])}</code>"
                          for t, s, r, b in rows) or ms("all_parsed")
    elif cmd == "/status":
        def q(s):
            return db.execute(s).fetchone()[0]
        out = ms("status", last_ok=STATE["last_ok"] or ms("never"), errors=STATE["errors"],
                 last_error=e(STATE["last_error"]),
                 waiting=q("select count(*) from sms_raw where sent=0"),
                 stored=q("select count(*) from events"),
                 noise=q("select count(*) from sms_raw where rail='noise'"),
                 dups=q("select count(*) from sms_raw where rail='dup'"),
                 hidden=q("select count(*) from sms_raw where rail='skip'"),
                 problems=e(", ".join(sorted(PROBLEMS)) or ms("none")),
                 up=int((time.time() - STATE["started"]) // 60), ver=VERSION)
    elif cmd in ("/export", "/backup"):
        path = export_csv(db) if cmd == "/export" else backup_db(db)
        try:
            send_file(cid, path, os.path.basename(path), thread)
        finally:
            if os.path.exists(path):
                os.remove(path)
        return
    else:
        out = ms("unknown")
    send_one(cid, out, thread)


def chat_ok(cid):
    return cid in CHATS or cid in MIGRATED.values()


def handle_update(db, u):
    try:
        record_seen(db, u)
    except Exception as ex:
        log("record_seen failed:", ex)
    msg = u.get("message") or {}
    text = (msg.get("text") or "").strip()
    cid = str(msg.get("chat", {}).get("id", ""))
    if not text.startswith("/") or not chat_ok(cid):
        return
    parts = text.split()
    cmd, _, target = parts[0].lower().partition("@")
    if target and _TG.bot_user and target != _TG.bot_user.lower():
        return                                       # meant for another bot
    if cmd not in KNOWN and not target:
        return                                       # other bots' commands: stay quiet
    _TG.api_base, _TG.token = TG_API, TOKEN
    if not _TG.user_ok(cid, msg.get("from"), CONTROL):
        return
    thread = str(msg.get("message_thread_id", "")) if msg.get("is_topic_message") else ""
    try:
        reply(db, cid, cmd, parts[1:], thread)       # answer in the topic the command came from
    except Exception as ex:
        log("command error:", type(ex).__name__, ex)
        send_one(cid, "⚠️ " + html.escape(str(ex)[:200]), thread)


def listen():
    db = conn()
    offset = int(meta_get(db, "offset", 0))
    while True:
        try:
            r = tg("getUpdates", {"offset": offset, "timeout": 25}, timeout=40)
            for u in r.get("result", []):
                offset = u["update_id"] + 1
                meta_set(db, "offset", offset)
                handle_update(db, u)
        except TgError as ex:
            log("listener error:", ex)
            time.sleep(30 if ex.code in (401, 409) else 5)
        except Exception as ex:
            log("listener error:", type(ex).__name__, ex)
            time.sleep(5)


def setup_menu():
    _TG.api_base, _TG.token = TG_API, TOKEN
    _TG.setup_menu(LANG)


# ------------------------------------------------------------------- tools
def find_chats():
    r = tg("getUpdates", {"timeout": 0})
    seen, topics = {}, {}
    for u in r.get("result", []):
        for k in ("message", "edited_message", "channel_post", "my_chat_member", "chat_member"):
            msg = u.get(k) or {}
            c = msg.get("chat")
            if c:
                seen[c["id"]] = (c.get("type"), c.get("title") or c.get("username") or c.get("first_name"))
                if msg.get("is_topic_message") and msg.get("message_thread_id"):
                    topic = ((msg.get("reply_to_message") or {}).get("forum_topic_created") or {}).get("name", "")
                    topics.setdefault(c["id"], {})[msg["message_thread_id"]] = topic
    if not seen:
        print("Nothing yet. In the group, send a command such as /start@YourBotName (inside the topic "
              "you want), then run this again with the bot stopped.")
    for cid, (typ, name) in seen.items():
        print(f"{cid}\t{typ}\t{name}")
        for t, n in topics.get(cid, {}).items():
            print(f"    topic id {t}  {n}")


def check():
    """Explains why posting fails: wrong token, wrong id, bot not in the group, wrong topic."""
    try:
        me = tg("getMe")["result"]
    except Exception as ex:
        return print("Bot token rejected:", ex, "\nCheck BOT_TOKEN in .env.")
    print(f"Bot: @{me.get('username')} (id {me.get('id')})")
    for c in CHATS:
        c = str(MIGRATED.get(c, c))
        try:
            ch = tg("getChat", {"chat_id": c})["result"]
        except TgError as ex:
            print(f"{c}: {ex.desc}\n  -> The bot cannot see this chat. Either the id is wrong "
                  f"(run: python bot.py --find-chats) or @{me.get('username')} is not a member of the group.")
            continue
        print(f"{c}: {ch.get('title')} ({ch.get('type')}, topics {'ON' if ch.get('is_forum') else 'off'})")
        try:
            st = tg("getChatMember", {"chat_id": c, "user_id": me["id"]})["result"]
            print(f"  bot status: {st.get('status')}")
            if st.get("status") in ("left", "kicked"):
                print("  -> Add the bot to the group again.")
            if st.get("status") == "restricted" and not st.get("can_send_messages", True):
                print("  -> The bot is muted. Allow it to send messages.")
        except TgError as ex:
            print("  member check failed:", ex.desc)
        if ch.get("is_forum"):
            if TOPIC:
                print(f"  posting to topic id {TOPIC}")
            else:
                print("  no TOPIC_ID set: cards go to the General topic. To use another topic, "
                      "run --find-chats after sending a command inside that topic.")
        err = send_one(c, "✅ Check OK: the bot can post here.")
        print("  test message:", "sent" if err is None else err)


def demo():
    db = init_and_conn()
    try:
        MIGRATED.update(json.loads(meta_get(db, "chat_map", "{}")))
    finally:
        db.close()
    p = {"kind": "ok", "direction": "in", "amount": 250.0, "balance": 1250.0, "fee": None,
         "party": "01001234567", "ref": "123456789"}
    text = card("vf", "VF-Cash", datetime.now().strftime("%F %T"), p, "", today=(1750.0, 4))
    for c in CHATS:
        print(c, send_one(c, text) or "sent")


def preview(text, sender=""):
    body = text
    out = {"hidden_code": bool(OTP.search(fold_ar(body).lower())), "rail": detect_rail(sender, body)}
    p = parse(body)
    out["parsed"] = p
    out["card"] = card(out["rail"], sender, datetime.now().strftime("%F %T"), p, body) if p else ""
    return out


def reparse(raw_id):
    db = conn()
    try:
        init_db(db)
        r = db.execute("select id,sender,body,received,rail from sms_raw where id=?", (raw_id,)).fetchone()
        if not r:
            return {"ok": False, "msg": "Message not found."}
        rid, sender, body, recv, rail0 = r
        if rail0 == "skip" or OTP.search(fold_ar(body).lower()):
            return {"ok": False, "msg": "Security-code messages are never processed."}
        if db.execute("select 1 from events where raw_id=?", (rid,)).fetchone():
            return {"ok": False, "msg": "This message already has a payment."}
        p = parse(body)
        if p is None:
            return {"ok": False, "msg": "The current rules still see no payment in this message."}
        rail = detect_rail(sender, body)
        today = None
        if p["kind"] == "ok":
            if p["ref"] and db.execute("select 1 from events where rail=? and ref=?", (rail, p["ref"])).fetchone():
                return {"ok": False, "msg": "A payment with the same reference already exists."}
            warn = gap_check(db, rail, p)
            db.execute("insert into events(raw_id,rail,direction,amount,balance,party,ref,received,status,fee) "
                       "values(?,?,?,?,?,?,?,?,?,?)",
                       (rid, rail, p["direction"], p["amount"], p["balance"], p["party"], p["ref"], recv,
                        "provisional", p["fee"]))
            today = day_total(db, p["direction"], recv[:10], rail if TODAY_SCOPE == "rail" else None) if TODAY_TOTAL else None
        else:
            warn = None
        t_kind = p["direction"] if p["kind"] == "ok" else "alert"
        db.execute("update sms_raw set rail=?, tg_text=?, sent=0, delivered='', topic_kind=? where id=?",
                   (rail, card(rail, sender, recv, p, body, today, warn), t_kind, rid))
        db.commit()
        return {"ok": True, "msg": f"Done ({p['kind']}). The card will be posted within {POLL} seconds."}
    finally:
        db.close()


def cli_reconcile(rail, amount):
    db = conn()
    try:
        init_db(db)
        return reconcile(db, [rail, amount])
    finally:
        db.close()


def cli_report():
    db = conn()
    try:
        init_db(db)
        MIGRATED.update(json.loads(meta_get(db, "chat_map", "{}")))
        text = report_text(db)
        if not text:
            return "No payments today."
        errs = send_all(text)
        return f"Failed: {errs[0]}" if errs and all(errs) else "Report sent."
    finally:
        db.close()


def init_and_conn():
    db = conn()
    init_db(db)
    return db


def main():
    a = sys.argv[1:]
    if a[:1] == ["--rules-default"]:
        print(json.dumps(DEFAULT_RULES, ensure_ascii=False, indent=2))
        return
    if a[:1] == ["--rules-presets"]:
        print(json.dumps(BANK_PRESETS, ensure_ascii=False, indent=2))
        return
    if len(a) > 1 and a[0] == "--parse":
        print(json.dumps(parse(a[1]), ensure_ascii=False, indent=2))
        return
    if len(a) > 1 and a[0] == "--preview":
        print(json.dumps(preview(a[1], a[2] if len(a) > 2 else ""), ensure_ascii=False))
        return
    if len(a) > 1 and a[0] == "--reparse":
        print(json.dumps(reparse(int(a[1])), ensure_ascii=False))
        return
    if len(a) > 2 and a[0] == "--reconcile":
        print(cli_reconcile(a[1], a[2]))
        return
    if not TOKEN:
        sys.exit("Fill BOT_TOKEN first (dashboard: Settings)")
    if a[:1] == ["--find-chats"]:
        return find_chats()
    if a[:1] == ["--check"]:
        db = init_and_conn()
        try:
            MIGRATED.update(json.loads(meta_get(db, "chat_map", "{}")))
        finally:
            db.close()
        if not CHATS:
            sys.exit("Fill CHAT_ID first (dashboard: Settings, Chats seen)")
        return check()
    if a[:1] == ["--report"]:
        print(cli_report())
        return
    if a[:1] == ["--demo"]:
        if not CHATS:
            sys.exit("Fill CHAT_ID first")
        return demo()
    if fcntl is not None:
        lock = open(os.path.join(HERE, ".lock"), "w")
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except OSError:
            sys.exit("Already running")
    with open(PID_FILE, "w") as f:
        f.write(str(os.getpid()))
    atexit.register(lambda: os.path.exists(PID_FILE) and os.remove(PID_FILE))
    try:
        subprocess.run(["termux-wake-lock"], check=False)
    except OSError:
        pass
    db = conn()
    init_db(db)
    MIGRATED.update(json.loads(meta_get(db, "chat_map", "{}")))
    first = meta_get(db, "init") is None
    setup_menu()
    threading.Thread(target=listen, daemon=True).start()
    heartbeat(db, "starting")
    if not CHATS:
        log("setup mode: CHAT_ID is empty. Open the dashboard, Settings, Chats seen.")
        while True:
            heartbeat(db, "setup")
            time.sleep(5)
    if NOTIFY_START:
        send_all(ms("started") + (ms("first_note") if first and not BACKFILL else ""))
    limit, last_ping = 200, 0
    while True:
        try:
            for m in sorted(read_sms(limit), key=lambda m: (str(m.get("received", "")), m.get("_id", 0))):
                if relevant(m):
                    process(db, m, silent=first and not BACKFILL)
            limit = 60
            if first:
                meta_set(db, "init", datetime.now().isoformat())
                first = False
            STATE.update(last_ok=datetime.now().strftime("%F %T"), errors=0, last_error="")
            solved("sms", ms("s_sms"))
            flush(db)
            maybe_daily(db)
            heartbeat(db, "running")
            if HEALTHCHECK_URL and time.time() - last_ping > 300:
                try:
                    urllib.request.urlopen(HEALTHCHECK_URL, timeout=10).read()
                    last_ping = time.time()
                except Exception as ex:
                    log("healthcheck ping failed:", ex)
        except Exception as ex:
            STATE["errors"] += 1
            STATE["last_error"] = str(ex)[:100]
            log("poll error:", type(ex).__name__, ex)
            if STATE["errors"] >= 3:
                problem("sms", ms("p_sms", err=STATE["last_error"]))
            heartbeat(db, "running")
        time.sleep(POLL)


if __name__ == "__main__":
    main()
__PI_BOT_PY__
cat > "$APP/manager.py" <<'__PI_MANAGER_PY__'
#!/usr/bin/env python3
"""payment-inbox manager (Termux).

Keeps bot.py running (restarts it if it crashes) and serves the web dashboard.
Open http://127.0.0.1:8080 in the phone's browser. Standard library only.
"""
import base64
import csv
try:
    import fcntl
except ImportError:
    fcntl = None
import hashlib
import hmac
import io
import json
import logging
import os
import re
import secrets
import signal
import socket
import sqlite3
import subprocess
import sys
import threading
import time
import urllib.parse
import urllib.request
from datetime import datetime
from http.cookies import SimpleCookie
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from logging.handlers import RotatingFileHandler

HERE = os.path.dirname(os.path.abspath(__file__))
if HERE not in sys.path:
    sys.path.insert(0, HERE)

import db as pi_db  # noqa: E402
import sms_parser as pi_parser  # noqa: E402


def P(name):
    return os.path.join(HERE, name)


ENV_FILE, RULES_FILE, DASH_FILE, STATE_FILE = P(".env"), P("rules.json"), P("dashboard.json"), P("manager_state.json")
BOT, BOT_PID, BOT_ERR, BOT_LOG, MGR_LOG = P("bot.py"), P("bot.pid"), P("bot.err"), P("bot.log"), P("manager.log")
DB_PATH, UI_FILE = P("payment_inbox.sqlite3"), P("ui.html")

logger = logging.getLogger("mgr")
logger.setLevel(logging.INFO)
_fh = RotatingFileHandler(MGR_LOG, maxBytes=200_000, backupCount=1, encoding="utf-8", delay=True)
_fh.setFormatter(logging.Formatter("%(asctime)s %(message)s"))
logger.addHandler(_fh)
logger.addHandler(logging.StreamHandler())


def log(*a):
    logger.info(" ".join(str(x) for x in a))


# ---------------------------------------------------------------- settings
DEFAULTS = {"BOT_TOKEN": "", "CHAT_ID": "", "TOPIC_ID": "", "TOPIC_IN_ID": "", "TOPIC_OUT_ID": "",
            "TOPIC_ALERT_ID": "", "CONTROL": "members", "LANGUAGE": "en",
            "SENDERS": "VF-Cash,Vodafone,InstaPay", "KEYWORDS": "instapay,إنستاباي,انستاباي,vodafone cash,فودافون كاش",
            "SHOW_RAW": "0", "SHOW_BALANCE": "1", "SHOW_FEE": "1", "SHOW_REF": "1",
            "TODAY_TOTAL": "1", "TODAY_SCOPE": "all", "NOTIFY_START": "1",
            "DAILY_REPORT": "", "AUTO_BACKUP": "off", "POLL_SECONDS": "15",
            "BACKFILL": "0", "HEALTHCHECK_URL": ""}


def read_env():
    d = {}
    if os.path.exists(ENV_FILE):
        for line in open(ENV_FILE, encoding="utf-8"):
            s = line.strip()
            if s and not s.startswith("#") and "=" in s:
                k, v = s.split("=", 1)
                d[k.strip()] = v.strip().strip("'\"")
    return d


def write_env(updates):
    """Change only the given keys. An empty value removes the line (the default applies)."""
    lines = open(ENV_FILE, encoding="utf-8").read().splitlines() if os.path.exists(ENV_FILE) else []
    seen, out = set(), []
    for line in lines:
        s = line.strip()
        if s and not s.startswith("#") and "=" in s:
            k = s.split("=", 1)[0].strip()
            if k in updates:
                seen.add(k)
                if updates[k] != "":
                    out.append(f"{k}={updates[k]}")
                continue
        out.append(line)
    for k, v in updates.items():
        if k not in seen and v != "":
            out.append(f"{k}={v}")
    tmp = ENV_FILE + ".tmp"
    with open(tmp, "w", encoding="utf-8") as f:
        f.write("\n".join(out) + "\n")
    os.chmod(tmp, 0o600)
    os.replace(tmp, ENV_FILE)


def validate_settings(v, env):
    """Returns (clean values to write, errors by key)."""
    clean, err = {}, {}
    for k in DEFAULTS:
        if k not in v:
            continue
        x = str(v[k]).strip()
        if "\n" in x or "\r" in x:
            err[k] = "No line breaks."
            continue
        if k == "BOT_TOKEN":
            if x == "":
                continue                                   # keep the saved token
            if not re.fullmatch(r"\d{5,}:[A-Za-z0-9_-]{20,}", x):
                err[k] = "This does not look like a bot token (like 123456:ABC...)."
                continue
        elif k == "CHAT_ID" and x and not re.fullmatch(r"-?\d+(,\s*-?\d+)*", x):
            err[k] = "Numbers only, like -1001234567890."
        elif k in ("TOPIC_ID", "TOPIC_IN_ID", "TOPIC_OUT_ID", "TOPIC_ALERT_ID") and x and not re.fullmatch(r"\d+", x):
            err[k] = "Digits only."
        elif k == "CONTROL" and x not in ("members", "admins"):
            err[k] = "Choose members or admins."
        elif k == "LANGUAGE" and x not in ("en", "ar"):
            err[k] = "Choose en or ar."
        elif k == "SENDERS" and not [s for s in x.split(",") if s.strip()]:
            err[k] = "At least one sender name."
        elif k in ("SHOW_RAW", "SHOW_BALANCE", "SHOW_FEE", "SHOW_REF", "TODAY_TOTAL", "NOTIFY_START", "BACKFILL") and x not in ("0", "1"):
            err[k] = "Invalid."
        elif k == "TODAY_SCOPE" and x not in ("all", "rail"):
            err[k] = "Choose all or rail."
        elif k == "AUTO_BACKUP" and x not in ("off", "daily", "weekly"):
            err[k] = "Choose off, daily, or weekly."
        elif k == "DAILY_REPORT" and x and not re.fullmatch(r"([01]\d|2[0-3]):[0-5]\d", x):
            err[k] = "Use HH:MM, like 22:00."
        elif k == "POLL_SECONDS" and not (x.isdigit() and 5 <= int(x) <= 3600):
            err[k] = "A number from 5 to 3600."
        elif k == "HEALTHCHECK_URL" and x and not x.startswith(("http://", "https://")):
            err[k] = "Must start with https://"
        if k not in err:
            clean[k] = x.replace(" ", "") if k in ("CHAT_ID",) else x
    return clean, err


# ------------------------------------------------------------ dashboard auth
def load_cfg():
    try:
        return json.load(open(DASH_FILE, encoding="utf-8"))
    except (OSError, ValueError):
        return {}


def save_cfg(c):
    tmp = DASH_FILE + ".tmp"
    with open(tmp, "w", encoding="utf-8") as f:
        json.dump(c, f)
    os.chmod(tmp, 0o600)
    os.replace(tmp, DASH_FILE)


def hash_pw(pw, salt):
    return hashlib.pbkdf2_hmac("sha256", pw.encode(), bytes.fromhex(salt), 150_000).hex()


def set_password(c, pw):
    c["salt"] = secrets.token_hex(16)
    c["hash"] = hash_pw(pw, c["salt"])


def check_pw(pw):
    c = load_cfg()
    return "hash" in c and hmac.compare_digest(hash_pw(pw, c["salt"]), c["hash"])


SESSIONS = {}          # token -> {"csrf":..., "exp":...}
FAILS = {}             # ip -> (count, locked_until)
SESSION_SECONDS = 12 * 3600


def new_session():
    now = time.time()
    for k in [k for k, v in SESSIONS.items() if v["exp"] <= now]:
        SESSIONS.pop(k, None)
    tok = secrets.token_urlsafe(32)
    SESSIONS[tok] = {"csrf": secrets.token_urlsafe(16), "exp": now + SESSION_SECONDS}
    return tok


# -------------------------------------------------------------- bot control
def pid_alive(pid):
    try:
        os.kill(pid, 0)
    except ProcessLookupError:
        return False
    except PermissionError:
        return True
    try:
        if open(f"/proc/{pid}/stat").read().split(") ")[-1].split()[0] == "Z":
            return False
    except OSError:
        pass
    return True


def tail_text(path, n):
    try:
        with open(path, "rb") as f:
            f.seek(0, 2)
            size = f.tell()
            f.seek(max(0, size - 600_000))
            data = f.read().decode("utf-8", "replace")
    except OSError:
        return ""
    return "\n".join(data.splitlines()[-n:])


class Supervisor(threading.Thread):
    def __init__(self):
        super().__init__(daemon=True)
        try:
            self.want = bool(json.load(open(STATE_FILE)).get("want", True))
        except (OSError, ValueError):
            self.want = True
        self.proc, self.started_at, self.fails, self.next_try = None, 0.0, 0, 0.0
        self.restarts, self.last_error, self.lock = 0, "", threading.RLock()
        self.expected = False                              # True while we stop the bot on purpose

    def save(self):
        json.dump({"want": self.want}, open(STATE_FILE, "w"))

    def pid(self):
        if self.proc is not None:
            if self.proc.poll() is None:
                return self.proc.pid
            self.on_exit(self.proc.returncode)
            self.proc = None
        try:
            pid = int(open(BOT_PID).read().strip())
        except (OSError, ValueError):
            return None
        return pid if pid_alive(pid) else None

    def on_exit(self, code):
        if self.expected:                                  # stopped from the dashboard: not an error
            self.expected, self.last_error, self.fails = False, "", 0
            return
        ran = time.time() - self.started_at
        self.fails = self.fails + 1 if ran < 30 else 0
        self.next_try = time.time() + (min(60, 2 ** self.fails) if self.fails else 2)
        err = tail_text(BOT_ERR, 8).strip()
        self.last_error = (err[-500:] or f"The bot stopped (exit code {code}).") if code not in (0, None) or err else ""
        log("bot exited", code, self.last_error[:120])

    def start_bot(self):
        with self.lock:
            if self.pid() or not read_env().get("BOT_TOKEN"):
                return                                     # no token yet: nothing to start
            err = open(BOT_ERR, "wb")
            self.proc = subprocess.Popen([sys.executable, BOT], cwd=HERE, stdin=subprocess.DEVNULL,
                                         stdout=err, stderr=err, start_new_session=True)
            err.close()
            self.started_at, self.last_error = time.time(), ""
            self.restarts += 1
            log("bot started, pid", self.proc.pid)

    def stop_bot(self):
        with self.lock:
            self.want = False
            self.save()
            pid = self.pid()
            if not pid:
                return
            self.expected = True
            try:
                os.kill(pid, signal.SIGTERM)
            except ProcessLookupError:
                pass
            for _ in range(40):
                if not self.pid():
                    return
                time.sleep(0.2)
            try:
                os.kill(pid, signal.SIGKILL)
            except ProcessLookupError:
                pass
            time.sleep(0.5)
            self.pid()

    def restart_bot(self):
        with self.lock:
            self.stop_bot()
            self.want, self.fails, self.next_try = True, 0, 0.0
            self.save()
            self.start_bot()

    def begin(self):
        with self.lock:
            self.want, self.fails, self.next_try = True, 0, 0.0
            self.save()
            self.start_bot()

    def run(self):
        while True:
            try:
                pid = self.pid()
                if self.want and not pid and time.time() >= self.next_try:
                    self.start_bot()
                elif pid and self.started_at and time.time() - self.started_at > 60:
                    self.fails = 0
            except Exception as ex:
                log("supervisor error:", ex)
            time.sleep(2)


SUP = Supervisor()


def run_bot_cli(args, timeout=60, extra_env=None):
    env = dict(os.environ)
    env.update(extra_env or {})
    try:
        p = subprocess.run([sys.executable, BOT] + args, cwd=HERE, capture_output=True, text=True,
                           timeout=timeout, env=env)
        return (p.stdout + ("\n" + p.stderr if p.stderr.strip() else "")).strip()
    except subprocess.TimeoutExpired:
        return "Timed out."


# ------------------------------------------------------------------ database
def bot_version():
    try:
        m = re.search(r'VERSION\s*=\s*"([^"]+)"', open(BOT, encoding="utf-8").read())
        return m.group(1) if m else "1.0.0"
    except OSError:
        return "1.0.0"


def ensure_schema():
    c = sqlite3.connect(DB_PATH)
    try:
        pi_db.init_db(c)
        if "topic_kind" not in {r[1] for r in c.execute("pragma table_info(sms_raw)")}:
            c.execute("alter table sms_raw add column topic_kind text default ''")
            c.commit()
    finally:
        c.close()


def db():
    c = sqlite3.connect(DB_PATH, timeout=20)
    c.row_factory = sqlite3.Row
    c.execute("pragma journal_mode=wal")
    return c


def meta(c, k, d=None):
    r = c.execute("select v from meta where k=?", (k,)).fetchone()
    return r[0] if r else d


def ips():
    out = set()
    try:
        s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        s.connect(("8.8.8.8", 80))
        out.add(s.getsockname()[0])
        s.close()
    except OSError:
        pass
    return sorted(out)


# ----------------------------------------------------------------------- api
def api_status():
    c = db()
    try:
        hb = json.loads(meta(c, "hb", "null") or "null")
        env = read_env()
        pid = SUP.pid()
        if hb and pid and hb.get("pid") != pid:
            hb = None                                          # heartbeat of an earlier process
        q = lambda s, *a: c.execute(s, a).fetchone()[0]
        today = datetime.now().strftime("%F")
        rows = c.execute(
            "select rail, sum(case direction when 'in' then amount else 0 end) in_sum, "
            "sum(case when direction='in' then 1 else 0 end) in_n, "
            "sum(case direction when 'out' then amount else 0 end) out_sum, "
            "sum(case when direction='out' then 1 else 0 end) out_n from events "
            "where substr(received,1,10)=? and status!='void' group by rail order by rail", (today,)).fetchall()
        latest = c.execute("select id,rail,direction,amount,party,received from events where status!='void' "
                           "order by received desc, id desc limit 8").fetchall()
        uptime = 0
        if pid and hb and hb.get("pid") == pid:
            uptime = int(time.time() - hb.get("started", time.time()))
        return {
            "version": bot_version(),
            "sup": {"want": SUP.want, "running": bool(pid), "pid": pid, "uptime": uptime,
                    "restarts": SUP.restarts, "last_error": SUP.last_error},
            "hb": hb,
            "settings": {"token_set": bool(env.get("BOT_TOKEN")), "chat_set": bool(env.get("CHAT_ID"))},
            "today": [dict(r) for r in rows],
            "latest": [dict(r) for r in latest],
            "counts": {
                "waiting": q("select count(*) from sms_raw where sent=0"),
                "stored": q("select count(*) from events where status!='void'"),
                "unparsed": q("select count(*) from sms_raw r where rail not in ('skip','dup','noise') and not exists "
                              "(select 1 from events e where e.raw_id=r.id)"),
                "noise": q("select count(*) from sms_raw where rail='noise'"),
                "dups": q("select count(*) from sms_raw where rail='dup'"),
                "hidden": q("select count(*) from sms_raw where rail='skip'"),
            },
        }
    finally:
        c.close()


def api_payments(qs):
    where, args = ["1=1"], []
    if qs.get("rail"):
        where.append("e.rail=?")
        args.append(qs["rail"])
    if qs.get("status"):
        where.append("e.status=?")
        args.append(qs["status"])
    if qs.get("q"):
        where.append("(e.party like ? or e.ref like ? or e.category like ? or e.note like ? "
                     "or r.body like ? or cast(e.amount as text) like ?)")
        args += [f"%{qs['q']}%"] * 6
    off = int(qs.get("offset") or 0)
    c = db()
    try:
        rows = c.execute("select e.*, r.body, r.sender from events e left join sms_raw r on r.id=e.raw_id "
                         f"where {' and '.join(where)} order by e.received desc, e.id desc limit 41 offset ?",
                         args + [off]).fetchall()
        return {"items": [dict(r) for r in rows[:40]], "more": len(rows) > 40}
    finally:
        c.close()


def to_float(x, required=False):
    x = str(x).strip().replace(",", "")
    if x == "":
        if required:
            raise ValueError("The amount is required.")
        return None
    return float(x)


def api_payment_edit(pid, v):
    fields = {}
    try:
        if "direction" in v:
            if v["direction"] not in ("in", "out"):
                return {"error": "Invalid direction."}
            fields["direction"] = v["direction"]
        if "amount" in v:
            fields["amount"] = to_float(v["amount"], True)
        for k in ("balance", "fee"):
            if k in v:
                fields[k] = to_float(v[k])
    except ValueError as ex:
        return {"error": str(ex) if "required" in str(ex) else "Numbers only."}
    if "rail" in v:
        if v["rail"] not in ("vf", "instapay", "other"):
            return {"error": "Invalid rail."}
        fields["rail"] = v["rail"]
    if "status" in v:
        if v["status"] not in ("provisional", "confirmed", "old", "void"):
            return {"error": "Invalid status."}
        fields["status"] = v["status"]
    for k, col in (("party", "party"), ("ref", "ref"), ("time", "received"),
                   ("category", "category"), ("note", "note")):
        if k in v:
            val = str(v[k]).strip()[:200]
            fields[col] = val if k in ("category", "note") else (val or None)
    if not fields:
        return {"error": "Nothing to change."}
    c = db()
    try:
        cur = c.execute(f"update events set {', '.join(k + '=?' for k in fields)} where id=?", list(fields.values()) + [pid])
        c.commit()
        return {"ok": True} if cur.rowcount else {"error": "Payment not found."}
    finally:
        c.close()


def api_payment_resend(pid):
    c = db()
    try:
        r = c.execute("select raw_id from events where id=?", (pid,)).fetchone()
        if not r or not r["raw_id"]:
            return {"error": "No original message for this payment."}
        c.execute("update sms_raw set sent=0, delivered='' where id=?", (r["raw_id"],))
        c.commit()
        return {"ok": True}
    finally:
        c.close()


def api_messages(qs):
    kind, off = qs.get("kind", "all"), int(qs.get("offset") or 0)
    cond = {"unparsed": "r.rail not in ('skip','dup','noise') and not exists (select 1 from events e where e.raw_id=r.id)",
            "noise": "r.rail='noise'", "dup": "r.rail='dup'", "skip": "r.rail='skip'"}.get(kind, "1=1")
    args = []
    if qs.get("q"):
        cond += " and (r.body like ? or r.sender like ?)"
        args = [f"%{qs['q']}%"] * 2
    c = db()
    try:
        rows = c.execute("select r.id,r.sender,r.body,r.received,r.rail,(select id from events e where e.raw_id=r.id) as event_id "
                         f"from sms_raw r where {cond} order by r.id desc limit 41 offset ?", args + [off]).fetchall()
        return {"items": [dict(r) for r in rows[:40]], "more": len(rows) > 40}
    finally:
        c.close()


def api_logs(qs):
    n = max(10, min(int(qs.get("n") or 200), 2000))
    src = qs.get("src", "bot")
    if src == "err":
        return {"text": tail_text(BOT_ERR, n)}
    if src == "manager":
        return {"text": tail_text(MGR_LOG, n)}
    text = tail_text(BOT_LOG, n)
    if len(text.splitlines()) < n and os.path.exists(BOT_LOG + ".1"):
        text = tail_text(BOT_LOG + ".1", n - len(text.splitlines())) + "\n" + text
    return {"text": text.strip("\n")}


DEFAULT_RULES = {}


def rules_defaults():
    if not DEFAULT_RULES:
        try:
            DEFAULT_RULES.update(json.loads(run_bot_cli(["--rules-default"], 20)))
        except ValueError:
            pass
    return DEFAULT_RULES


def api_rules_get():
    d = rules_defaults()
    cur = json.loads(json.dumps(d))
    try:
        f = json.load(open(RULES_FILE, encoding="utf-8"))
        for k in cur:
            if isinstance(f.get(k), list):
                cur[k] = f[k]
    except (OSError, ValueError):
        pass
    return {"rules": cur, "defaults": d, "presets": pi_parser.BANK_PRESETS}


def clean_rules(r):
    d = rules_defaults()
    out = {}
    for k in d:
        lst = r.get(k, d[k])
        if not isinstance(lst, list) or len(lst) > 500:
            raise ValueError(f"Invalid list: {k}")
        out[k] = [str(x).strip()[:80] for x in lst if str(x).strip() and "\n" not in str(x)]
    return out


def api_tg_token(token):
    token = token or read_env().get("BOT_TOKEN", "")
    if not token:
        return {"error": "Enter a token first."}
    try:
        with urllib.request.urlopen(f"https://api.telegram.org/bot{token}/getMe", timeout=15) as r:
            return {"ok": True, "username": json.load(r)["result"]["username"]}
    except Exception:
        return {"error": "Telegram rejected the token or cannot be reached."}


def export_csv_bytes():
    c = db()
    try:
        buf = io.StringIO()
        w = csv.writer(buf)
        w.writerow(["id", "received", "rail", "direction", "amount", "fee", "balance",
                    "party", "ref", "status", "category", "note"])
        w.writerows(c.execute("select id,received,rail,direction,amount,fee,balance,party,ref,status,category,note "
                              "from events order by received, id").fetchall())
        return ("\ufeff" + buf.getvalue()).encode("utf-8")
    finally:
        c.close()


def backup_bytes():
    path = P("dl_backup.tmp")
    src = dst = None
    try:
        src, dst = sqlite3.connect(DB_PATH), sqlite3.connect(path)
        src.backup(dst)
        dst.close()
        dst = None
        src.close()
        src = None
        with open(path, "rb") as f:
            return f.read()
    finally:
        if dst is not None:
            dst.close()
        if src is not None:
            src.close()
        if os.path.exists(path):
            os.remove(path)


def restore_backup_b64(b64_data):
    if not b64_data or not isinstance(b64_data, str):
        return {"error": "No backup file provided."}
    try:
        raw = base64.b64decode(b64_data, validate=True)
    except Exception:
        return {"error": "Invalid backup encoding."}
    if len(raw) < 100 or not raw.startswith(b"SQLite format 3\x00"):
        return {"error": "This file is not a valid SQLite database."}
    tmp = P("restore_upload.tmp")
    src = dst = None
    was_running = bool(SUP.pid()) or SUP.want
    try:
        with open(tmp, "wb") as f:
            f.write(raw)
        src = sqlite3.connect(tmp)
        chk = src.execute("pragma quick_check").fetchone()
        if not chk or chk[0] != "ok":
            return {"error": "Database integrity check failed."}
        tables = {r[0] for r in src.execute("select name from sqlite_master where type='table'")}
        if not {"sms_raw", "events", "state", "meta"}.issubset(tables):
            return {"error": "This database is not a Payment Inbox backup."}
        if SUP.pid():
            SUP.stop_bot()
        dst = sqlite3.connect(DB_PATH, timeout=30)
        src.backup(dst)
        dst.commit()
        dst.close()
        dst = None
        src.close()
        src = None
        ensure_schema()
        if was_running and read_env().get("BOT_TOKEN"):
            SUP.begin()
        return {"ok": True}
    except sqlite3.DatabaseError:
        return {"error": "Could not read this SQLite database."}
    finally:
        if dst is not None:
            dst.close()
        if src is not None:
            src.close()
        if os.path.exists(tmp):
            os.remove(tmp)


def restart_self():
    log("restarting the dashboard")
    os.execv(sys.executable, [sys.executable, os.path.abspath(__file__)])


# ---------------------------------------------------------------------- http
class H(BaseHTTPRequestHandler):
    server_version = "PaymentInbox"

    def log_message(self, *a):
        pass

    # helpers
    def session(self):
        ck = SimpleCookie(self.headers.get("Cookie", ""))
        tok = ck["pi_session"].value if "pi_session" in ck else ""
        s = SESSIONS.get(tok)
        if s and s["exp"] > time.time():
            s["exp"] = time.time() + SESSION_SECONDS
            return tok, s
        SESSIONS.pop(tok, None)
        return None, None

    def send(self, code, body, ctype="application/json; charset=utf-8", headers=None):
        if isinstance(body, (dict, list)):
            body = json.dumps(body, ensure_ascii=False).encode("utf-8")
        elif isinstance(body, str):
            body = body.encode("utf-8")
        self.send_response(code)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        self.send_header("X-Frame-Options", "DENY")
        self.send_header("X-Content-Type-Options", "nosniff")
        self.send_header("Content-Security-Policy", "default-src 'self'; script-src 'unsafe-inline'; "
                         "style-src 'unsafe-inline'; img-src 'self' data:; frame-ancestors 'none'")
        for k, v in (headers or {}).items():
            self.send_header(k, v)
        self.end_headers()
        self.wfile.write(body)

    def host_ok(self):
        if load_cfg().get("lan"):
            return True
        local = ("127.0.0.1", "localhost", "[::1]")
        if self.headers.get("Host", "").split(":")[0] not in local:
            return False
        for h in ("Origin", "Referer"):
            v = self.headers.get(h, "")
            if v and (urllib.parse.urlparse(v).hostname or "") not in ("127.0.0.1", "localhost", "::1"):
                return False
        return True

    def body(self, max_bytes=2_000_000):
        n = int(self.headers.get("Content-Length") or 0)
        if n > max_bytes:
            raise ValueError("too large")
        raw = self.rfile.read(n) if n else b""
        return json.loads(raw.decode("utf-8")) if raw else {}

    def cookie_headers(self, tok):
        return {"Set-Cookie": f"pi_session={tok}; HttpOnly; SameSite=Strict; Path=/; Max-Age={SESSION_SECONDS}"}

    # routing
    def do_GET(self):
        self.route("GET")

    def do_POST(self):
        self.route("POST")

    def route(self, method):
        try:
            if not self.host_ok():
                return self.send(403, {"error": "Host not allowed"})
            u = urllib.parse.urlparse(self.path)
            path, qs = u.path, {k: v[0] for k, v in urllib.parse.parse_qs(u.query).items()}
            if method == "GET" and path == "/":
                return self.send(200, open(UI_FILE, encoding="utf-8").read(), "text/html; charset=utf-8")
            if method == "GET" and path == "/manifest.webmanifest":
                return self.send(200, {
                    "name": "Payment Inbox", "short_name": "PayInbox", "start_url": "/",
                    "display": "standalone", "background_color": "#0e1215", "theme_color": "#0f766e",
                    "icons": [{"src": "/icon.svg", "sizes": "any", "type": "image/svg+xml"}],
                }, "application/manifest+json; charset=utf-8")
            if method == "GET" and path == "/icon.svg":
                svg = ('<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 128 128">'
                       '<rect width="128" height="128" rx="28" fill="#0f766e"/>'
                       '<text x="64" y="80" font-size="64" text-anchor="middle" fill="#fff" '
                       'font-family="system-ui,sans-serif" font-weight="700">£</text></svg>')
                return self.send(200, svg, "image/svg+xml; charset=utf-8")
            tok, sess = self.session()
            cfg = load_cfg()
            if method == "GET" and path == "/api/state":
                return self.send(200, {"needs_setup": "hash" not in cfg, "authed": bool(sess),
                                       "csrf": sess["csrf"] if sess else ""})
            if method == "POST" and path in ("/api/login", "/api/setup"):
                return self.auth(path, cfg)
            if not sess:
                return self.send(401, {"error": "Not logged in"})
            if method == "POST" and self.headers.get("X-CSRF") != sess["csrf"]:
                return self.send(403, {"error": "Bad request token"})
            if method == "GET":
                return self.get(path, qs)
            return self.post(path, tok)
        except (BrokenPipeError, ConnectionResetError):
            pass
        except Exception as ex:
            log("request error:", self.path, type(ex).__name__, ex)
            try:
                self.send(500, {"error": f"{type(ex).__name__}: {ex}"})
            except Exception:
                pass

    def auth(self, path, cfg):
        d = self.body()
        pw = str(d.get("password", ""))
        now = time.time()
        for k in [k for k, (_, u) in FAILS.items() if u and u <= now]:
            FAILS.pop(k, None)
        ip = self.client_address[0]
        cnt, until = FAILS.get(ip, (0, 0))
        if until > now:
            return self.send(429, {"error": f"Too many attempts. Wait {int(until - now)} seconds."})
        if path == "/api/setup":
            if "hash" in cfg:
                return self.send(400, {"error": "A password is already set."})
            if len(pw) < 6:
                return self.send(400, {"error": "At least 6 characters."})
            set_password(cfg, pw)
            save_cfg(cfg)
        elif not check_pw(pw):
            cnt += 1
            FAILS[ip] = (cnt, time.time() + 60 if cnt >= 5 else 0)
            return self.send(401, {"error": "Wrong password."})
        FAILS.pop(ip, None)
        return self.send(200, {"ok": True}, headers=self.cookie_headers(new_session()))

    def get(self, path, qs):
        if path == "/api/status":
            return self.send(200, api_status())
        if path == "/api/payments":
            return self.send(200, api_payments(qs))
        if path == "/api/messages":
            return self.send(200, api_messages(qs))
        if path == "/api/logs":
            return self.send(200, api_logs(qs))
        if path == "/api/rules":
            return self.send(200, api_rules_get())
        if path == "/api/chats":
            c = db()
            try:
                seen = json.loads(meta(c, "seen_chats", "{}") or "{}")
            finally:
                c.close()
            return self.send(200, {"chats": seen})
        if path == "/api/settings":
            env, cfg = read_env(), load_cfg()
            vals = {k: env.get(k, DEFAULTS[k]) for k in DEFAULTS if k != "BOT_TOKEN"}
            tok = env.get("BOT_TOKEN", "")
            return self.send(200, {"values": vals, "token_set": bool(tok), "token_hint": tok[-4:],
                                   "presets": pi_parser.BANK_PRESETS,
                                   "network": {"lan": bool(cfg.get("lan")), "port": int(cfg.get("port", 8080)), "ips": ips()}})
        if path == "/download/export.csv":
            return self.send(200, export_csv_bytes(), "text/csv; charset=utf-8",
                             {"Content-Disposition": "attachment; filename=payments.csv"})
        if path == "/download/backup.sqlite3":
            return self.send(200, backup_bytes(), "application/octet-stream",
                             {"Content-Disposition": "attachment; filename=payment_inbox_backup.sqlite3"})
        return self.send(404, {"error": "Not found"})

    def post(self, path, tok):
        d = self.body(20_000_000 if path == "/api/backup/restore" else 2_000_000)
        if path == "/api/backup/restore":
            return self.send(200, restore_backup_b64(d.get("data", "")))
        m = re.fullmatch(r"/api/bot/(start|stop|restart)", path)
        if m:
            {"start": SUP.begin, "stop": SUP.stop_bot, "restart": SUP.restart_bot}[m.group(1)]()
            return self.send(200, {"ok": True})
        if path == "/api/logout":
            SESSIONS.pop(tok, None)
            return self.send(200, {"ok": True}, headers={"Set-Cookie": "pi_session=; Max-Age=0; Path=/"})
        if path in ("/api/telegram/demo", "/api/telegram/report", "/api/telegram/check"):
            arg = {"demo": "--demo", "report": "--report", "check": "--check"}[path.rsplit("/", 1)[1]]
            return self.send(200, {"output": run_bot_cli([arg], 90) or "(no output)"})
        if path == "/api/telegram/token":
            return self.send(200, api_tg_token(str(d.get("token", "")).strip()))
        if path == "/api/reconcile":
            rail, amt = str(d.get("rail", "")), str(d.get("amount", "")).strip()
            if not amt:
                return self.send(200, {"error": "Enter the balance."})
            return self.send(200, {"output": run_bot_cli(["--reconcile", rail, amt], 30)})
        m = re.fullmatch(r"/api/payments/(\d+)", path)
        if m:
            return self.send(200, api_payment_edit(int(m.group(1)), d.get("values", {})))
        m = re.fullmatch(r"/api/payments/(\d+)/resend", path)
        if m:
            return self.send(200, api_payment_resend(int(m.group(1))))
        m = re.fullmatch(r"/api/messages/(\d+)/reparse", path)
        if m:
            try:
                return self.send(200, json.loads(run_bot_cli(["--reparse", m.group(1)], 30).splitlines()[-1]))
            except (ValueError, IndexError):
                return self.send(200, {"error": "The bot could not process this message."})
        if path == "/api/rules":
            try:
                rules = clean_rules(d.get("rules", {}))
            except ValueError as ex:
                return self.send(200, {"error": str(ex)})
            json.dump(rules, open(RULES_FILE, "w", encoding="utf-8"), ensure_ascii=False, indent=1)
            if d.get("restart") and SUP.want:
                threading.Thread(target=SUP.restart_bot, daemon=True).start()
            return self.send(200, {"ok": True})
        if path == "/api/rules/test":
            try:
                rules = clean_rules(d.get("rules", {}))
            except ValueError as ex:
                return self.send(200, {"error": str(ex)})
            out = run_bot_cli(["--preview", str(d.get("text", ""))[:2000], str(d.get("sender", ""))[:60]], 20,
                              {"PI_RULES_JSON": json.dumps(rules, ensure_ascii=False)})
            try:
                return self.send(200, json.loads(out.splitlines()[-1]))
            except (ValueError, IndexError):
                return self.send(200, {"error": out[-300:] or "Test failed."})
        if path == "/api/logs/clear":
            for f in (BOT_LOG, BOT_LOG + ".1", BOT_ERR, MGR_LOG):
                if os.path.exists(f):
                    open(f, "w").close()
            return self.send(200, {"ok": True})
        if path == "/api/settings":
            env = read_env()
            clean, err = validate_settings(d.get("values", {}), env)
            if err:
                return self.send(200, {"errors": err})
            write_env(clean)
            if d.get("restart") and clean and read_env().get("BOT_TOKEN") and (SUP.want or clean.get("BOT_TOKEN")):
                threading.Thread(target=SUP.restart_bot, daemon=True).start()
            return self.send(200, {"ok": True})
        if path == "/api/password":
            if not check_pw(str(d.get("old", ""))):
                return self.send(200, {"error": "The current password is wrong."})
            new = str(d.get("new", ""))
            if len(new) < 6:
                return self.send(200, {"error": "At least 6 characters."})
            cfg = load_cfg()
            set_password(cfg, new)
            save_cfg(cfg)
            keep = SESSIONS.get(tok)                         # log out other devices, keep this one
            SESSIONS.clear()
            if keep:
                SESSIONS[tok] = keep
            return self.send(200, {"ok": True})
        if path == "/api/network":
            port = str(d.get("port", "")).strip()
            if not (port.isdigit() and 1024 <= int(port) <= 65535):
                return self.send(200, {"error": "Port must be 1024 to 65535."})
            cfg = load_cfg()
            cfg["lan"], cfg["port"] = bool(d.get("lan")), int(port)
            save_cfg(cfg)
            threading.Timer(1.0, restart_self).start()
            return self.send(200, {"ok": True, "url": f"http://{self.headers.get('Host', '127.0.0.1').split(':')[0]}:{port}/"})
        return self.send(404, {"error": "Not found"})


def main():
    if fcntl is not None:
        lock = open(P("manager.lock"), "w")
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except OSError:
            sys.exit("The manager is already running")
    open(P("manager.pid"), "w").write(str(os.getpid()))
    ensure_schema()
    SUP.start()
    if SUP.want and not SUP.pid():
        SUP.next_try = 0
    cfg = load_cfg()
    port, host = int(cfg.get("port", 8080)), "0.0.0.0" if cfg.get("lan") else "127.0.0.1"
    try:
        srv = ThreadingHTTPServer((host, port), H)
    except OSError as ex:
        log("cannot open the dashboard port:", ex)
        sys.exit(1)
    srv.daemon_threads = True
    log(f"dashboard on http://{host}:{port}")
    try:
        srv.serve_forever()
    except KeyboardInterrupt:
        pass


if __name__ == "__main__":
    main()
__PI_MANAGER_PY__
cat > "$APP/ui.html" <<'__PI_UI_HTML__'
<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1,viewport-fit=cover">
<meta name="color-scheme" content="light dark">
<meta name="theme-color" content="#0f766e">
<link rel="manifest" href="/manifest.webmanifest">
<link rel="icon" href="/icon.svg" type="image/svg+xml">
<title>Payment Inbox</title>
<style>
:root{--bg:#f3f5f7;--card:#fff;--text:#1b1f24;--muted:#667085;--line:#e4e7ec;--accent:#0f766e;--accent-bg:#d9f5f1;--bad:#b42318;--bad-bg:#fee4e2;--warn:#b54708;--warn-bg:#fef0c7;--ok:#067647;--ok-bg:#d1fadf;--shadow:0 1px 2px rgba(16,24,40,.06)}
@media (prefers-color-scheme:dark){:root{--bg:#0e1215;--card:#161b20;--text:#e7ecf1;--muted:#98a2b3;--line:#262f38;--accent:#2dd4bf;--accent-bg:#11302d;--bad:#fda29b;--bad-bg:#3a1613;--warn:#fec84b;--warn-bg:#3a2a0a;--ok:#75e0a7;--ok-bg:#0f2f1e;--shadow:none}}
*{box-sizing:border-box}
html{-webkit-text-size-adjust:100%}
body{margin:0;background:var(--bg);color:var(--text);font:15px/1.5 system-ui,-apple-system,"Segoe UI",Roboto,"Noto Naskh Arabic","Noto Sans Arabic",sans-serif;padding:0 0 calc(70px + env(safe-area-inset-bottom))}
header{position:sticky;top:0;z-index:5;background:var(--card);border-bottom:1px solid var(--line);display:flex;align-items:center;gap:10px;padding:calc(10px + env(safe-area-inset-top)) 14px 10px}
header h1{font-size:17px;margin:0;flex:1}
main{max-width:760px;margin:0 auto;padding:14px}
nav{position:fixed;bottom:0;inset-inline:0;background:var(--card);border-top:1px solid var(--line);display:flex;padding-bottom:env(safe-area-inset-bottom);z-index:6}
nav button{flex:1;background:none;border:0;color:var(--muted);padding:9px 2px 8px;font:inherit;font-size:11.5px;display:flex;flex-direction:column;align-items:center;gap:2px;cursor:pointer}
nav button span{font-size:19px;line-height:1}
nav button.on{color:var(--accent);font-weight:600}
.card{background:var(--card);border:1px solid var(--line);border-radius:14px;padding:14px;margin-bottom:12px;box-shadow:var(--shadow)}
.card h2{font-size:14px;margin:0 0 10px;color:var(--muted);font-weight:600;letter-spacing:.02em}
.row{display:flex;gap:8px;flex-wrap:wrap;align-items:center}
.row>.grow{flex:1;min-width:0}
.pill{display:inline-flex;align-items:center;gap:6px;border-radius:999px;padding:4px 12px;font-weight:600;font-size:14px}
.pill i{width:9px;height:9px;border-radius:50%;background:currentColor;display:inline-block}
.p-ok{background:var(--ok-bg);color:var(--ok)}.p-bad{background:var(--bad-bg);color:var(--bad)}.p-warn{background:var(--warn-bg);color:var(--warn)}.p-mute{background:var(--line);color:var(--muted)}
button.btn,a.btn{font:inherit;font-weight:600;border:1px solid var(--line);background:var(--card);color:var(--text);border-radius:10px;padding:9px 14px;cursor:pointer;text-decoration:none;display:inline-block}
button.btn:active{transform:scale(.98)}
.btn.primary{background:var(--accent);border-color:var(--accent);color:#fff}
@media (prefers-color-scheme:dark){.btn.primary{color:#04201d}}
.btn.danger{color:var(--bad);border-color:var(--bad)}
.btn.sm{padding:5px 10px;font-size:13px}
.btn[disabled]{opacity:.5}
input,select,textarea{font:inherit;color:var(--text);background:var(--bg);border:1px solid var(--line);border-radius:10px;padding:9px 11px;width:100%}
textarea{min-height:92px;resize:vertical;font-family:ui-monospace,Menlo,Consolas,monospace;font-size:13.5px}
label{display:block;font-weight:600;margin:12px 0 4px}
.help{color:var(--muted);font-size:12.5px;margin:3px 0 0}
.chk{display:flex;gap:10px;align-items:flex-start;margin:12px 0 0}
.chk input{width:20px;height:20px;margin-top:2px;flex:none}
.chk b{font-weight:600}
.alert{border-radius:12px;padding:10px 12px;margin-bottom:12px;font-size:14px}
.a-bad{background:var(--bad-bg);color:var(--bad)}.a-warn{background:var(--warn-bg);color:var(--warn)}.a-ok{background:var(--ok-bg);color:var(--ok)}
.muted{color:var(--muted)}.small{font-size:12.5px}
.item{border-top:1px solid var(--line);padding:10px 0}
.item:first-child{border-top:0}
.amt{font-weight:700;font-size:16px;font-variant-numeric:tabular-nums}
.in{color:var(--ok)}.out{color:var(--bad)}
.chip{display:inline-block;border-radius:999px;padding:1px 9px;font-size:12px;background:var(--line);color:var(--muted);margin-inline-end:4px}
.chip.on{background:var(--accent-bg);color:var(--accent);font-weight:600}
.filters{display:flex;gap:6px;overflow:auto;padding-bottom:8px;margin-bottom:6px}
.filters .chip{cursor:pointer;padding:5px 12px;font-size:13px;white-space:nowrap;border:0;font-family:inherit}
details{border-top:1px solid var(--line)}
details:first-of-type{border-top:0}
summary{list-style:none;cursor:pointer;padding:10px 0}
summary::-webkit-details-marker{display:none}
pre.raw{white-space:pre-wrap;word-break:break-word;background:var(--bg);border-radius:10px;padding:9px 11px;margin:6px 0;font-family:ui-monospace,Menlo,Consolas,monospace;font-size:12.5px;direction:auto}
pre.log{white-space:pre-wrap;word-break:break-all;background:#0b0f12;color:#cbd5e1;border-radius:12px;padding:10px;font-family:ui-monospace,Menlo,Consolas,monospace;font-size:12px;max-height:62vh;overflow:auto;direction:ltr;text-align:left}
pre.log .e{color:#fca5a5}.log .w{color:#fcd34d}
.grid2{display:grid;grid-template-columns:1fr 1fr;gap:10px}
.preview{background:var(--bg);border-radius:12px;padding:10px 12px;line-height:1.7;white-space:pre-wrap;word-break:break-word}
#toast{position:fixed;inset-inline:12px;bottom:calc(78px + env(safe-area-inset-bottom));z-index:20;display:none}
#toast div{max-width:560px;margin:0 auto;background:#111827;color:#fff;border-radius:12px;padding:11px 14px;box-shadow:0 6px 20px rgba(0,0,0,.3);white-space:pre-wrap}
#modal{position:fixed;inset:0;background:rgba(0,0,0,.5);z-index:30;display:none;align-items:center;justify-content:center;padding:16px}
#modal .box{background:var(--card);border-radius:16px;padding:16px;max-width:560px;width:100%;max-height:80vh;overflow:auto}
.center{max-width:380px;margin:12vh auto 0;padding:0 14px}
.kv{display:flex;justify-content:space-between;gap:10px;padding:5px 0;border-top:1px solid var(--line)}
.kv:first-child{border-top:0}
</style>
</head>
<body>
<div id="app"></div>
<div id="toast"><div></div></div>
<div id="modal"><div class="box"><pre class="raw" id="modal-text"></pre><div class="row" style="margin-top:10px"><button class="btn" id="modal-cancel" data-act="closeModal" style="display:none"></button><button class="btn primary" id="modal-ok" data-act="okModal">OK</button></div></div></div>
<script>
"use strict";
const I18N = {
en: {
app:"Payment Inbox", home:"Home", payments:"Payments", messages:"Messages", rules:"Rules", logs:"Logs", settings:"Settings",
login:"Log in", logout:"Log out", password:"Password", newpass:"Create a dashboard password", newpass_help:"At least 6 characters. You need it every time you open the dashboard.", create:"Create password", wrongpass:"Wrong password.",
running:"Running", stopped:"Stopped", starting:"Starting…", setup:"Waiting for the group", setup_token:"Bot token missing", noheart:"Not responding",
start:"Start", stop:"Stop", restart:"Restart", beat:"Last signal {n}s ago", uptime:"Up for {n}",
need_token:"Add your bot token in Settings to begin.", need_chat:"Choose the group in Settings, under Chats seen. Add the bot to the group and send /start@YourBotName in the topic first.",
no_beat:"The bot process is running but has not reported for over a minute.", last_error:"Last error", problems:"Open problems",
today:"Today", received:"Received", sent:"Sent", none_today:"No payments yet today.", latest:"Latest payments", none:"Nothing yet.",
quick:"Quick actions", test_card:"Send a test card", send_report:"Send today's report", check_tg:"Check Telegram", done:"Done.", working:"Working…",
queue:"Waiting to send", stored:"Payments stored", unparsed:"Not understood", noise:"Ignored promos", dups:"Duplicates dropped", hidden:"Hidden security codes",
all:"All", rail:"Rail", status:"Status", search:"Search", vf:"Vodafone Cash", instapay:"InstaPay", other:"Bank / other",
provisional:"Pending", confirmed:"Confirmed", old:"Earlier", void:"Voided",
in:"Received", out:"Sent", amount:"Amount", balance:"Balance", fee:"Fee", party:"Other party", ref:"Reference", time:"Time", direction:"Direction",
save:"Save", saved:"Saved.", void_btn:"Void", restore:"Restore", resend:"Post again", more:"Load more", export:"Export CSV", backup:"Download backup",
reconcile:"Check a real balance", reconcile_help:"Type the balance your wallet shows now. The bot compares it with the SMS ledger.", check:"Check",
k_all:"All", k_unparsed:"Not understood", k_noise:"Ignored", k_dup:"Duplicates", k_skip:"Hidden codes",
reparse:"Read again with current rules", sender:"Sender", msg_text:"Message text",
rules_help:"One word or phrase per line. Matching ignores case and Arabic letter variants. Save, and the bot restarts with the new rules.",
r_credit:"Money received words", r_credit_h:"A message with one of these is a payment received.",
r_debit:"Money sent words", r_debit_h:"A message with one of these is a payment sent.",
r_fail:"Failed transaction words", r_fail_h:"Shown as a warning card and never counted as money.",
r_ignore:"Always ignore words", r_ignore_h:"Messages containing these are treated as promotions and never posted.",
r_otp:"Security code words", r_otp_h:"Messages with these are never stored or posted. OTP and verification code are always on.",
r_amount_words:"Words before the amount", r_amount_words_h:"For example: amount.",
r_currency_words:"Words after the amount", r_currency_words_h:"Currency names such as EGP.",
r_balance_words:"Balance words", r_balance_words_h:"The number after these is the balance.",
r_fee_words:"Fee words", r_fee_words_h:"The number after these is a fee.",
r_ref_words:"Reference words", r_ref_words_h:"The code after these is the transaction reference.",
r_party_words:"Other-party words", r_party_words_h:"A phone number or address after these is the other party.",
reset_defaults:"Reset to defaults", sure:"Are you sure?", test_rules:"Test a message", test_help:"Paste a real SMS. The test uses the rules above even before you save them.", test:"Test",
t_kind:"Result", t_hidden:"This looks like a security code. It would be hidden and never posted.", t_none:"No payment found. It would be ignored.", t_card:"Card preview",
logs_bot:"Bot", logs_err:"Startup output", logs_mgr:"Dashboard", lines:"Lines", refresh:"Refresh", clear:"Clear", auto:"Auto refresh", empty_log:"(empty)",
telegram:"Telegram", s_BOT_TOKEN:"Bot token", s_CHAT_ID:"Group id", s_TOPIC_ID:"Topic id", s_CONTROL:"Who can use commands", s_LANGUAGE:"Language of cards",
s_SENDERS:"SMS senders to watch", s_KEYWORDS:"Words that also count", s_SHOW_RAW:"Show original SMS under each card", s_TODAY_TOTAL:"Show today's total on cards",
s_NOTIFY_START:"Post a message when the bot starts", s_DAILY_REPORT:"Daily report time", s_POLL_SECONDS:"Check SMS every (seconds)", s_BACKFILL:"Import old messages on the first run",
s_HEALTHCHECK_URL:"Dead-phone alert URL",
h_BOT_TOKEN:"From @BotFather. Kept private: it is never shown again.", h_CHAT_ID:"Starts with -100 for a supergroup. Use Chats seen below to fill it.", h_TOPIC_ID:"Only for groups with topics. Empty posts in General.",
h_CONTROL:"Members: everyone in the group. Admins: only group admins.", h_SENDERS:"Exact names, separated by commas. Add your bank.", h_KEYWORDS:"Words in the message body, separated by commas.",
h_DAILY_REPORT:"Like 22:00. Empty = off.", h_POLL_SECONDS:"Minimum 5.", h_BACKFILL:"Only matters before the first run.", h_HEALTHCHECK_URL:"A healthchecks.io ping URL. Alerts you if the phone dies.",
members:"Everyone in the group", admins:"Group admins only", en_:"English", ar_:"Arabic",
test_token:"Test token", chats_seen:"Chats seen", chats_help:"The bot lists every chat it hears from. Add it to your group and send /start@YourBotName inside the topic you want.",
use_group:"Use this group", use_topic:"Use this topic", use_general:"General topic", none_chats:"No chats yet.",
save_restart:"Save and restart bot", errors_fix:"Please fix the highlighted fields.",
dashboard:"Dashboard", change_pass:"Change password", old_pass:"Current password", new_pass:"New password", lan:"Allow other devices on the same Wi-Fi", lan_help:"Anyone on that Wi-Fi who knows the password can open the dashboard. Traffic is not encrypted. Keep this off unless you need it.", port:"Port", apply_restart:"Apply (restarts the dashboard)",
open_at:"Open at", data:"Data", clear_logs:"Clear all logs",
tg_ok:"Token works. Bot: @{n}", tg_bad:"Telegram rejected the token.",
ok_btn:"OK", cancel_btn:"Cancel", confirm_btn:"Confirm", up_min:"{m} min", up_hm:"{h} h {m} min", version:"Version",
category:"Category", note:"Note",
s_TOPIC_IN_ID:"Incoming payments topic id", h_TOPIC_IN_ID:"Optional. Empty = use main Topic id.",
s_TOPIC_OUT_ID:"Outgoing payments topic id", h_TOPIC_OUT_ID:"Optional. Empty = use main Topic id.",
s_TOPIC_ALERT_ID:"Alerts & backups topic id", h_TOPIC_ALERT_ID:"Optional. Empty = use main Topic id.",
s_SHOW_BALANCE:"Show balance on cards", s_SHOW_FEE:"Show fee on cards", s_SHOW_REF:"Show reference on cards",
s_TODAY_SCOPE:"Today's total counts", h_TODAY_SCOPE:"Choose whether the card total sums all rails or only that rail.",
all_rails:"All rails combined", same_rail:"Same rail only",
s_AUTO_BACKUP:"Automatic backup to Telegram", h_AUTO_BACKUP:"Sends a database backup to the group automatically.",
off:"Off", daily:"Daily", weekly:"Weekly",
presets_label:"Quick bank presets (tap to add sender)", preset_added:"Added {n} to senders.",
restore_bk:"Restore backup", restore_help:"Upload a .sqlite3 backup file to replace the current ledger.", restore_pick:"Choose .sqlite3 file", restore_confirm:"Restore this backup? Current payments and settings in the database will be replaced.", restore_ok:"Backup restored.",
wiz_title:"Setup Wizard", wiz_open:"Run setup wizard", wiz_skip:"Skip to dashboard", wiz_next:"Next", wiz_back:"Back", wiz_finish:"Finish setup",
wiz_s1:"Step 1 of 4 · Bot Token", wiz_s1_h:"Create a bot with @BotFather, paste its token below, and tap Test token.",
wiz_s2:"Step 2 of 4 · Group & Topic", wiz_s2_h:"Add the bot to your Telegram group and send /start@YourBotName inside the target topic. Detected chats appear automatically below.",
wiz_s3:"Step 3 of 4 · Language & Banks", wiz_s3_h:"Choose the language for Telegram cards and tap the banks/wallets you use.",
wiz_s4:"Step 4 of 4 · Verify & Start", wiz_s4_h:"Save your settings, check the Telegram connection, and send a test card.",
wiz_step_save:"Save settings & start bot", wiz_wait:"Listening for /start in your group…"
},
ar: {
app:"صندوق المدفوعات", home:"الرئيسية", payments:"العمليات", messages:"الرسائل", rules:"القواعد", logs:"السجل", settings:"الإعدادات",
login:"دخول", logout:"خروج", password:"كلمة المرور", newpass:"أنشئ كلمة مرور للوحة التحكم", newpass_help:"6 أحرف على الأقل. ستحتاجها في كل مرة تفتح فيها اللوحة.", create:"إنشاء كلمة المرور", wrongpass:"كلمة المرور غير صحيحة.",
running:"يعمل", stopped:"متوقف", starting:"جارٍ التشغيل…", setup:"بانتظار اختيار المجموعة", setup_token:"رمز البوت غير موجود", noheart:"لا يستجيب",
start:"تشغيل", stop:"إيقاف", restart:"إعادة تشغيل", beat:"آخر إشارة منذ {n} ثانية", uptime:"يعمل منذ {n}",
need_token:"أضف رمز البوت من الإعدادات للبدء.", need_chat:"اختر المجموعة من الإعدادات في قسم المحادثات المرصودة. أضف البوت إلى المجموعة وأرسل /start@اسم_البوت داخل الموضوع أولًا.",
no_beat:"عملية البوت تعمل لكنها لم ترسل أي إشارة منذ أكثر من دقيقة.", last_error:"آخر خطأ", problems:"مشاكل حالية",
today:"اليوم", received:"المستلم", sent:"المحوَّل", none_today:"لا توجد عمليات اليوم بعد.", latest:"آخر العمليات", none:"لا شيء بعد.",
quick:"إجراءات سريعة", test_card:"إرسال بطاقة تجريبية", send_report:"إرسال تقرير اليوم", check_tg:"فحص تلغرام", done:"تم.", working:"جارٍ العمل…",
queue:"بانتظار الإرسال", stored:"عدد العمليات", unparsed:"رسائل غير مفهومة", noise:"إعلانات متجاهلة", dups:"رسائل مكررة", hidden:"رموز أمان مخفية",
all:"الكل", rail:"القناة", status:"الحالة", search:"بحث", vf:"فودافون كاش", instapay:"إنستاباي", other:"بنك / أخرى",
provisional:"قيد التأكيد", confirmed:"مؤكدة", old:"سابقة", void:"ملغاة",
in:"مستلم", out:"محوَّل", amount:"المبلغ", balance:"الرصيد", fee:"الرسوم", party:"الطرف الآخر", ref:"المرجع", time:"الوقت", direction:"النوع",
save:"حفظ", saved:"تم الحفظ.", void_btn:"إلغاء العملية", restore:"استرجاع", resend:"نشر مرة أخرى", more:"تحميل المزيد", export:"تصدير CSV", backup:"تحميل نسخة احتياطية",
reconcile:"مطابقة الرصيد الفعلي", reconcile_help:"اكتب الرصيد الظاهر الآن في محفظتك. يقارنه البوت بسجل الرسائل.", check:"مطابقة",
k_all:"الكل", k_unparsed:"غير مفهومة", k_noise:"متجاهلة", k_dup:"مكررة", k_skip:"رموز مخفية",
reparse:"قراءة مرة أخرى بالقواعد الحالية", sender:"المرسل", msg_text:"نص الرسالة",
rules_help:"كلمة أو عبارة في كل سطر. لا يفرّق البحث بين الحروف الكبيرة والصغيرة ولا بين أشكال الحروف العربية. احفظ وسيعاد تشغيل البوت بالقواعد الجديدة.",
r_credit:"كلمات الاستلام", r_credit_h:"الرسالة التي تحتوي إحداها تعتبر عملية استلام.",
r_debit:"كلمات التحويل", r_debit_h:"الرسالة التي تحتوي إحداها تعتبر عملية تحويل.",
r_fail:"كلمات العملية الفاشلة", r_fail_h:"تظهر كبطاقة تحذير ولا تُحسب كمبلغ.",
r_ignore:"كلمات تُتجاهل دائمًا", r_ignore_h:"الرسائل التي تحتويها تعتبر إعلانات ولا تُنشر.",
r_otp:"كلمات رموز الأمان", r_otp_h:"الرسائل التي تحتويها لا تُحفظ ولا تُنشر. كلمتا OTP ورمز التحقق مفعلتان دائمًا.",
r_amount_words:"كلمات قبل المبلغ", r_amount_words_h:"مثل: مبلغ.",
r_currency_words:"كلمات بعد المبلغ", r_currency_words_h:"أسماء العملة مثل جنيه.",
r_balance_words:"كلمات الرصيد", r_balance_words_h:"الرقم بعدها هو الرصيد.",
r_fee_words:"كلمات الرسوم", r_fee_words_h:"الرقم بعدها هو الرسوم.",
r_ref_words:"كلمات المرجع", r_ref_words_h:"الكود بعدها هو رقم المرجع.",
r_party_words:"كلمات الطرف الآخر", r_party_words_h:"رقم الهاتف أو العنوان بعدها هو الطرف الآخر.",
reset_defaults:"استعادة الافتراضي", sure:"هل أنت متأكد؟", test_rules:"اختبار رسالة", test_help:"الصق رسالة حقيقية. يستخدم الاختبار القواعد أعلاه حتى قبل حفظها.", test:"اختبار",
t_kind:"النتيجة", t_hidden:"تبدو هذه رمز أمان. ستُخفى ولن تُنشر.", t_none:"لم يتم العثور على عملية. ستُتجاهل.", t_card:"معاينة البطاقة",
logs_bot:"البوت", logs_err:"مخرجات التشغيل", logs_mgr:"اللوحة", lines:"عدد الأسطر", refresh:"تحديث", clear:"مسح", auto:"تحديث تلقائي", empty_log:"(فارغ)",
telegram:"تلغرام", s_BOT_TOKEN:"رمز البوت", s_CHAT_ID:"رقم المجموعة", s_TOPIC_ID:"رقم الموضوع", s_CONTROL:"من يستخدم الأوامر", s_LANGUAGE:"لغة البطاقات",
s_SENDERS:"أسماء مرسلي الرسائل", s_KEYWORDS:"كلمات تُعتبر أيضًا", s_SHOW_RAW:"إظهار الرسالة الأصلية تحت كل بطاقة", s_TODAY_TOTAL:"إظهار إجمالي اليوم في البطاقة",
s_NOTIFY_START:"نشر رسالة عند تشغيل البوت", s_DAILY_REPORT:"وقت التقرير اليومي", s_POLL_SECONDS:"فحص الرسائل كل (ثانية)", s_BACKFILL:"استيراد الرسائل القديمة عند أول تشغيل",
s_HEALTHCHECK_URL:"رابط تنبيه توقف الهاتف",
h_BOT_TOKEN:"من @BotFather. يبقى سريًا ولا يُعرض مرة أخرى.", h_CHAT_ID:"يبدأ بـ -100 للمجموعات الكبيرة. استخدم قسم المحادثات المرصودة لتعبئته.", h_TOPIC_ID:"للمجموعات ذات المواضيع فقط. إذا تُرك فارغًا يُنشر في الموضوع العام.",
h_CONTROL:"الأعضاء: كل من في المجموعة. المشرفون: مشرفو المجموعة فقط.", h_SENDERS:"الأسماء كما تظهر تمامًا، مفصولة بفواصل. أضف اسم البنك.", h_KEYWORDS:"كلمات داخل نص الرسالة، مفصولة بفواصل.",
h_DAILY_REPORT:"مثل 22:00. اتركه فارغًا للإيقاف.", h_POLL_SECONDS:"الحد الأدنى 5.", h_BACKFILL:"يؤثر فقط قبل أول تشغيل.", h_HEALTHCHECK_URL:"رابط من healthchecks.io ينبهك إذا توقف الهاتف.",
members:"كل من في المجموعة", admins:"مشرفو المجموعة فقط", en_:"English", ar_:"العربية",
test_token:"اختبار الرمز", chats_seen:"المحادثات المرصودة", chats_help:"يعرض البوت كل محادثة وصلته منها رسالة. أضفه إلى مجموعتك وأرسل /start@اسم_البوت داخل الموضوع المطلوب.",
use_group:"استخدام هذه المجموعة", use_topic:"استخدام هذا الموضوع", use_general:"الموضوع العام", none_chats:"لا توجد محادثات بعد.",
save_restart:"حفظ وإعادة تشغيل البوت", errors_fix:"صحح الحقول المحددة.",
dashboard:"لوحة التحكم", change_pass:"تغيير كلمة المرور", old_pass:"كلمة المرور الحالية", new_pass:"كلمة المرور الجديدة", lan:"السماح لأجهزة أخرى على نفس الواي فاي", lan_help:"أي شخص على الشبكة يعرف كلمة المرور يستطيع فتح اللوحة، والاتصال غير مشفّر. اتركه مغلقًا إلا عند الحاجة.", port:"المنفذ", apply_restart:"تطبيق (يعيد تشغيل اللوحة)",
open_at:"افتح العنوان", data:"البيانات", clear_logs:"مسح كل السجلات",
tg_ok:"الرمز يعمل. البوت: @{n}", tg_bad:"رفض تلغرام هذا الرمز.",
ok_btn:"حسنًا", cancel_btn:"إلغاء", confirm_btn:"تأكيد", up_min:"{m} د", up_hm:"{h} س {m} د", version:"الإصدار",
category:"التصنيف", note:"ملاحظة",
s_TOPIC_IN_ID:"موضوع مدفوعات الاستلام", h_TOPIC_IN_ID:"اختياري. فارغ = يستخدم الموضوع الرئيسي.",
s_TOPIC_OUT_ID:"موضوع مدفوعات التحويل", h_TOPIC_OUT_ID:"اختياري. فارغ = يستخدم الموضوع الرئيسي.",
s_TOPIC_ALERT_ID:"موضوع التنبيهات والنسخ", h_TOPIC_ALERT_ID:"اختياري. فارغ = يستخدم الموضوع الرئيسي.",
s_SHOW_BALANCE:"إظهار الرصيد في البطاقة", s_SHOW_FEE:"إظهار الرسوم في البطاقة", s_SHOW_REF:"إظهار رقم المرجع في البطاقة",
s_TODAY_SCOPE:"حساب إجمالي اليوم", h_TODAY_SCOPE:"إجمالي كل القنوات معًا أم لنفس القناة فقط.",
all_rails:"كل القنوات معًا", same_rail:"نفس القناة فقط",
s_AUTO_BACKUP:"نسخة احتياطية تلقائية إلى تلغرام", h_AUTO_BACKUP:"إرسال نسخة من قاعدة البيانات إلى المجموعة تلقائيًا.",
off:"إيقاف", daily:"يوميًا", weekly:"أسبوعيًا",
presets_label:"اختصارات البنوك (اضغط للإضافة)", preset_added:"تمت إضافة {n} إلى المرسلين.",
restore_bk:"استعادة نسخة احتياطية", restore_help:"ارفع ملف .sqlite3 لاستبدال السجل الحالي.", restore_pick:"اختر ملف .sqlite3", restore_confirm:"هل تريد استعادة هذه النسخة؟ سيتم استبدال العمليات الحالية في قاعدة البيانات.", restore_ok:"تمت استعادة النسخة الاحتياطية.",
wiz_title:"معالج الإعداد", wiz_open:"تشغيل معالج الإعداد", wiz_skip:"تخطي إلى اللوحة", wiz_next:"التالي", wiz_back:"السابق", wiz_finish:"إنهاء الإعداد",
wiz_s1:"الخطوة 1 من 4 · رمز البوت", wiz_s1_h:"أنشئ بوتًا عبر @BotFather والصق الرمز هنا ثم اضغط اختبار الرمز.",
wiz_s2:"الخطوة 2 من 4 · المجموعة والموضوع", wiz_s2_h:"أضف البوت إلى مجموعتك وأرسل /start@اسم_البوت داخل الموضوع المطلوب. ستظهر المحادثات تلقائيًا بالأسفل.",
wiz_s3:"الخطوة 3 من 4 · اللغة والبنوك", wiz_s3_h:"اختر لغة بطاقات تلغرام واضغط على البنوك والمحافظ التي تستخدمها.",
wiz_s4:"الخطوة 4 من 4 · الفحص والتشغيل", wiz_s4_h:"احفظ الإعدادات، افحص الاتصال بتلغرام، وأرسل بطاقة تجريبية.",
wiz_step_save:"حفظ وتشغيل البوت", wiz_wait:"بانتظار /start في مجموعتك…"
}};
let lang = localStorage.getItem("lang") || "en";
const t = (k, v) => { let s = (I18N[lang] && I18N[lang][k]) || I18N.en[k] || k; if (v) for (const x in v) s = s.replace("{" + x + "}", v[x]); return s; };
const $ = (s, el) => (el || document).querySelector(s);
const $$ = (s, el) => Array.from((el || document).querySelectorAll(s));
const esc = s => String(s == null ? "" : s).replace(/[&<>"']/g, c => ({"&":"&amp;","<":"&lt;",">":"&gt;",'"':"&quot;","'":"&#39;"}[c]));
const money = n => (n == null ? "" : Number(n).toLocaleString("en-US", {minimumFractionDigits: 2, maximumFractionDigits: 2}));
const tgHtml = s => esc(s).replace(/&lt;(\/?)(b|i|code)&gt;/g, "<$1$2>");
let csrf = "", view = "home", timer = null, S = {}, wizSkipped = false, wizStep = 1, wizData = null;

async function api(path, body) {
  const o = {headers: {"X-CSRF": csrf}, credentials: "same-origin"};
  if (body !== undefined) { o.method = "POST"; o.headers["Content-Type"] = "application/json"; o.body = JSON.stringify(body); }
  const r = await fetch(path, o);
  if (r.status === 401) { await boot(); throw new Error("auth"); }
  const j = await r.json().catch(() => ({}));
  if (!r.ok && !j.error) j.error = "HTTP " + r.status;
  return j;
}
function toast(msg, ms) {
  const el = $("#toast"); $("div", el).textContent = msg; el.style.display = "block";
  clearTimeout(toast.t); toast.t = setTimeout(() => el.style.display = "none", ms || 3200);
}
let onConfirm = null, onCancel = null;
function modal(text, cb, cancelCb) {
  onConfirm = cb || null;
  onCancel = cancelCb || null;
  $("#modal-text").textContent = text;
  $("#modal-cancel").textContent = t("cancel_btn");
  $("#modal-cancel").style.display = cb ? "inline-block" : "none";
  $("#modal-ok").textContent = cb ? t("confirm_btn") : t("ok_btn");
  $("#modal-ok").className = cb ? "btn danger" : "btn";
  $("#modal").style.display = "flex";
}
function askConfirm(text) { return new Promise(res => modal(text, () => res(true), () => res(false))); }
function setLang(l) { lang = l; localStorage.setItem("lang", l); document.documentElement.lang = l; document.documentElement.dir = l === "ar" ? "rtl" : "ltr"; }

async function boot() {
  clearInterval(timer);
  const st = await (await fetch("/api/state", {credentials: "same-origin"})).json();
  csrf = st.csrf || "";
  setLang(lang);
  if (st.authed) return shell();
  $("#app").innerHTML = `<div class="center"><div class="card">
    <h1 style="font-size:20px;margin:0 0 6px">${t("app")}</h1>
    ${st.needs_setup ? `<p class="muted">${t("newpass")}</p>` : ""}
    <label>${t("password")}</label><input id="pw" type="password" autocomplete="${st.needs_setup ? "new-password" : "current-password"}">
    ${st.needs_setup ? `<p class="help">${t("newpass_help")}</p>` : ""}
    <p id="loginerr" class="help" style="color:var(--bad)"></p>
    <div class="row" style="margin-top:10px"><button class="btn primary grow" data-act="${st.needs_setup ? "setup" : "login"}">${st.needs_setup ? t("create") : t("login")}</button>
    <button class="btn" data-act="lang">${lang === "en" ? "العربية" : "English"}</button></div></div></div>`;
  $("#pw").addEventListener("keydown", e => { if (e.key === "Enter") $("[data-act=login],[data-act=setup]").click(); });
}

const TABS = [["home", "🏠"], ["payments", "💰"], ["messages", "✉️"], ["rules", "🧩"], ["logs", "📜"], ["settings", "⚙️"]];
async function shell() {
  $("#app").innerHTML = `<header><h1>${t("app")}</h1>
    <button class="btn sm" data-act="lang">${lang === "en" ? "ع" : "EN"}</button>
    <button class="btn sm" data-act="logout">${t("logout")}</button></header>
    <main id="main"></main>
    <nav>${TABS.map(([k, i]) => `<button data-act="tab" data-v="${k}" class="${k === view ? "on" : ""}"><span>${i}</span>${t(k)}</button>`).join("")}</nav>`;
  if (!wizSkipped && view === "home") {
    try {
      const st = await api("/api/status");
      if (!st.settings.token_set || !st.settings.chat_set) return showWizard(1);
    } catch (e) {}
  }
  show(view);
}
function show(v) {
  view = v; clearInterval(timer);
  $$("nav button").forEach(b => b.classList.toggle("on", b.dataset.v === v));
  $("#main").innerHTML = `<p class="muted">…</p>`;
  window.scrollTo(0, 0);
  ({home: vHome, payments: vPayments, messages: vMessages, rules: vRules, logs: vLogs, settings: vSettings})[v]();
}

// ------------------------------------------------------------------ home
function pill(s) {
  const hb = s.hb, age = hb ? Math.round(Date.now() / 1000 - hb.t) : null;
  if (!s.settings.token_set) return ["p-warn", t("setup_token")];
  if (s.sup.running) {
    if (hb && hb.mode === "setup") return ["p-warn", t("setup")];
    if (age === null || age > 90) return ["p-warn", t("noheart")];
    return ["p-ok", t("running")];
  }
  return s.sup.want ? ["p-warn", t("starting")] : ["p-mute", t("stopped")];
}
function uptime(sec) { const m = Math.floor(sec / 60); return m < 60 ? t("up_min", {m}) : t("up_hm", {h: Math.floor(m / 60), m: m % 60}); }
function payRow(e) {
  const inc = e.direction === "in";
  return `<div class="amt ${inc ? "in" : "out"}">${inc ? "+" : "−"}${money(e.amount)}${e.category ? ` <span class="chip">${esc(e.category)}</span>` : ""}</div>
    <div class="small muted">${esc(t(e.rail))} · ${esc(e.party || "")} · ${esc((e.received || "").slice(0, 16))}${e.note ? " · " + esc(e.note) : ""}</div>`;
}
async function vHome() {
  const render = async () => {
    let s; try { s = await api("/api/status"); } catch (e) { return; }
    if (view !== "home") return;
    S = s; const [cls, label] = pill(s), hb = s.hb;
    const age = hb ? Math.round(Date.now() / 1000 - hb.t) : null;
    let alerts = "";
    if (!s.settings.token_set) alerts += `<div class="alert a-warn">${t("need_token")}</div>`;
    else if (hb && hb.mode === "setup" && s.sup.running) alerts += `<div class="alert a-warn">${t("need_chat")}</div>`;
    if (s.sup.running && age !== null && age > 90 && !(hb && hb.mode === "setup")) alerts += `<div class="alert a-warn">${t("no_beat")}</div>`;
    if (hb && hb.problems && hb.problems.length) alerts += `<div class="alert a-bad"><b>${t("problems")}:</b> ${esc(hb.problems.join(", "))}${hb.last_error ? "<br>" + esc(hb.last_error) : ""}</div>`;
    if (!s.sup.running && s.sup.last_error) alerts += `<div class="alert a-bad"><b>${t("last_error")}:</b><br>${esc(s.sup.last_error)}</div>`;
    const tot = s.today.length ? s.today.map(r => `<div class="kv"><b>${esc(t(r.rail))}</b><span><span class="in">+${money(r.in_sum)}</span> (${r.in_n}) &nbsp; <span class="out">−${money(r.out_sum)}</span> (${r.out_n})</span></div>`).join("") : `<p class="muted">${t("none_today")}</p>`;
    $("#main").innerHTML = `
      <div class="card"><div class="row"><span class="pill ${cls}"><i></i>${label}</span><span class="grow muted small">${age !== null ? t("beat", {n: age}) : ""}${s.sup.running && s.sup.uptime ? " · " + t("uptime", {n: uptime(s.sup.uptime)}) : ""}</span></div>
        <div class="row" style="margin-top:12px">
          <button class="btn primary" data-act="bot" data-op="start" ${s.sup.running ? "disabled" : ""}>${t("start")}</button>
          <button class="btn" data-act="bot" data-op="restart">${t("restart")}</button>
          <button class="btn danger" data-act="bot" data-op="stop" ${s.sup.running ? "" : "disabled"}>${t("stop")}</button></div></div>
      ${alerts}
      <div class="card"><h2>${t("today")}</h2>${tot}</div>
      <div class="card"><h2>${t("latest")}</h2>${s.latest.length ? s.latest.map(e => `<div class="item">${payRow(e)}</div>`).join("") : `<p class="muted">${t("none")}</p>`}</div>
      <div class="card"><h2>${t("quick")}</h2><div class="row">
        <button class="btn" data-act="tgdemo">${t("test_card")}</button>
        <button class="btn" data-act="tgreport">${t("send_report")}</button>
        <button class="btn" data-act="tgcheck">${t("check_tg")}</button></div></div>
      <div class="card"><h2>${t("status")}${s.version ? ` <span class="muted small" style="font-weight:400">· v${esc(s.version)}</span>` : ""}</h2>
        <div class="kv"><span>${t("queue")}</span><b>${s.counts.waiting}</b></div>
        <div class="kv"><span>${t("stored")}</span><b>${s.counts.stored}</b></div>
        <div class="kv"><span>${t("unparsed")}</span><b>${s.counts.unparsed}</b></div>
        <div class="kv"><span>${t("noise")}</span><b>${s.counts.noise}</b></div>
        <div class="kv"><span>${t("dups")}</span><b>${s.counts.dups}</b></div>
        <div class="kv"><span>${t("hidden")}</span><b>${s.counts.hidden}</b></div></div>`;
  };
  await render(); timer = setInterval(render, 5000);
}

// -------------------------------------------------------------- payments
let P = {rail: "", status: "", q: "", offset: 0, items: []};
function vPayments() {
  P = {rail: "", status: "", q: "", offset: 0, items: []};
  $("#main").innerHTML = `
    <div class="card"><div class="row">
      <select id="f-rail" class="grow"><option value="">${t("rail")}: ${t("all")}</option><option value="vf">${t("vf")}</option><option value="instapay">${t("instapay")}</option><option value="other">${t("other")}</option></select>
      <select id="f-status" class="grow"><option value="">${t("status")}: ${t("all")}</option>${["provisional", "confirmed", "old", "void"].map(k => `<option value="${k}">${t(k)}</option>`).join("")}</select></div>
      <input id="f-q" placeholder="${t("search")}" style="margin-top:8px">
      <div class="row" style="margin-top:10px"><a class="btn sm" href="/download/export.csv">${t("export")}</a></div></div>
    <details class="card"><summary><b>${t("reconcile")}</b></summary><p class="help">${t("reconcile_help")}</p>
      <div class="row"><select id="rc-rail" style="width:auto"><option value="vf">${t("vf")}</option><option value="instapay">${t("instapay")}</option><option value="other">${t("other")}</option></select>
      <input id="rc-amt" inputmode="decimal" placeholder="1250.50" class="grow"><button class="btn primary" data-act="reconcile">${t("check")}</button></div></details>
    <div class="card" id="plist"></div><div id="pmore"></div>`;
  ["f-rail", "f-status"].forEach(id => $("#" + id).addEventListener("change", () => loadPayments(true)));
  let dt; $("#f-q").addEventListener("input", () => { clearTimeout(dt); dt = setTimeout(() => loadPayments(true), 350); });
  loadPayments(true);
}
async function loadPayments(reset) {
  if (reset) { P.offset = 0; P.items = []; }
  P.rail = $("#f-rail").value; P.status = $("#f-status").value; P.q = $("#f-q").value.trim();
  const r = await api(`/api/payments?rail=${P.rail}&status=${P.status}&q=${encodeURIComponent(P.q)}&offset=${P.offset}`);
  if (view !== "payments" || !$("#plist")) return;      // the user left this tab while loading
  P.items = P.items.concat(r.items || []); P.offset = P.items.length;
  $("#plist").innerHTML = P.items.length ? P.items.map(payDetail).join("") : `<p class="muted">${t("none")}</p>`;
  $("#pmore").innerHTML = r.more ? `<button class="btn" data-act="morepay" style="width:100%">${t("more")}</button>` : "";
}
function payDetail(e) {
  const inc = e.direction === "in", f = (k, v, type) => `<div><label class="small">${t(k)}</label><input data-f="${k}" value="${esc(v == null ? "" : v)}" ${type || ""}></div>`;
  const sel = (k, opts, cur, lab) => `<div><label class="small">${t(k)}</label><select data-f="${k}">${opts.map(o => `<option value="${o}" ${o === cur ? "selected" : ""}>${esc(lab ? t(o) : o)}</option>`).join("")}</select></div>`;
  return `<details data-id="${e.id}"><summary><div class="row"><div class="grow">${payRow(e)}</div><span class="chip ${e.status === "confirmed" ? "on" : ""}">${t(e.status)}</span></div></summary>
    <div class="grid2">${sel("direction", ["in", "out"], e.direction, 1)}${f("amount", e.amount, 'inputmode="decimal"')}${f("balance", e.balance, 'inputmode="decimal"')}${f("fee", e.fee, 'inputmode="decimal"')}
      ${f("party", e.party)}${f("ref", e.ref)}${sel("rail", ["vf", "instapay", "other"], e.rail, 1)}${sel("status", ["provisional", "confirmed", "old", "void"], e.status, 1)}
      ${f("category", e.category)}${f("note", e.note)}</div>
    ${f("time", e.received)}
    ${e.body ? `<pre class="raw">${esc(e.body)}</pre>` : ""}
    <div class="row" style="margin:8px 0 12px"><button class="btn primary sm" data-act="paysave" data-id="${e.id}">${t("save")}</button>
      ${e.status === "void" ? `<button class="btn sm" data-act="payvoid" data-id="${e.id}" data-v="0">${t("restore")}</button>` : `<button class="btn danger sm" data-act="payvoid" data-id="${e.id}" data-v="1">${t("void_btn")}</button>`}
      ${e.raw_id ? `<button class="btn sm" data-act="payresend" data-id="${e.id}">${t("resend")}</button>` : ""}</div></details>`;
}

// -------------------------------------------------------------- messages
let M = {kind: "all", q: "", items: [], more: false};
function vMessages() {
  M = {kind: "all", q: "", items: [], more: false};
  $("#main").innerHTML = `<div class="filters">${["all", "unparsed", "noise", "dup", "skip"].map(k => `<button class="chip ${k === "all" ? "on" : ""}" data-act="mkind" data-k="${k}">${t("k_" + k)}</button>`).join("")}</div>
    <input id="m-q" placeholder="${t("search")}" style="margin-bottom:10px"><div class="card" id="mlist"></div><div id="mmore"></div>`;
  let dt; $("#m-q").addEventListener("input", () => { clearTimeout(dt); dt = setTimeout(() => loadMessages(true), 350); });
  loadMessages(true);
}
async function loadMessages(reset) {
  if (reset) M.items = [];
  M.q = $("#m-q").value.trim();
  const r = await api(`/api/messages?kind=${M.kind}&q=${encodeURIComponent(M.q)}&offset=${M.items.length}`);
  if (view !== "messages" || !$("#mlist")) return;
  M.items = M.items.concat(r.items || []); M.more = r.more;
  $("#mlist").innerHTML = M.items.length ? M.items.map(m => `<div class="item"><div class="small muted">${esc((m.received || "").slice(0, 16))} · ${esc(m.sender)} · <span class="chip">${esc(m.rail)}</span>${m.event_id ? `<span class="chip on">✓</span>` : ""}</div>
    <pre class="raw">${esc(m.body)}</pre>${!m.event_id && m.rail !== "skip" ? `<button class="btn sm" data-act="reparse" data-id="${m.id}">${t("reparse")}</button>` : ""}</div>`).join("") : `<p class="muted">${t("none")}</p>`;
  $("#mmore").innerHTML = M.more ? `<button class="btn" data-act="moremsg" style="width:100%">${t("more")}</button>` : "";
}

// ----------------------------------------------------------------- rules
const RULE_KEYS = ["credit", "debit", "fail", "ignore", "otp", "amount_words", "currency_words", "balance_words", "fee_words", "ref_words", "party_words"];
let DEFAULTS = {};
async function vRules() {
  const r = await api("/api/rules"); DEFAULTS = r.defaults;
  if (view !== "rules") return;
  $("#main").innerHTML = `<div class="alert a-ok">${t("rules_help")}</div>
    ${RULE_KEYS.map(k => `<div class="card"><label style="margin-top:0">${t("r_" + k)}</label><p class="help" style="margin:0 0 6px">${t("r_" + k + "_h")}</p>
      <textarea data-rule="${k}" spellcheck="false">${esc((r.rules[k] || []).join("\n"))}</textarea></div>`).join("")}
    <div class="row" style="margin-bottom:14px"><button class="btn primary" data-act="rulesave">${t("save")}</button><button class="btn danger" data-act="rulereset">${t("reset_defaults")}</button></div>
    <div class="card"><h2>${t("test_rules")}</h2><p class="help" style="margin-top:0">${t("test_help")}</p>
      <label>${t("sender")}</label><input id="t-sender" placeholder="VF-Cash"><label>${t("msg_text")}</label><textarea id="t-text" dir="auto"></textarea>
      <div class="row" style="margin-top:10px"><button class="btn primary" data-act="ruletest">${t("test")}</button></div><div id="t-out"></div></div>`;
}
const readRules = () => { const o = {}; $$("[data-rule]").forEach(e => o[e.dataset.rule] = e.value.split("\n").map(x => x.trim()).filter(Boolean)); return o; };

// ------------------------------------------------------------------ logs
let L = {src: "bot", n: 200, auto: true};
function vLogs() {
  $("#main").innerHTML = `<div class="card"><div class="row">
    <select id="l-src" class="grow"><option value="bot">${t("logs_bot")}</option><option value="err">${t("logs_err")}</option><option value="manager">${t("logs_mgr")}</option></select>
    <select id="l-n" style="width:auto"><option>100</option><option selected>200</option><option>500</option><option>1000</option></select></div>
    <label class="chk" style="margin-top:8px"><input type="checkbox" id="l-auto" checked><span>${t("auto")}</span></label>
    <div class="row" style="margin-top:8px"><button class="btn sm" data-act="logrefresh">${t("refresh")}</button></div></div><pre class="log" id="logbox"></pre>`;
  ["l-src", "l-n"].forEach(id => $("#" + id).addEventListener("change", loadLogs));
  loadLogs(); timer = setInterval(() => { if ($("#l-auto") && $("#l-auto").checked) loadLogs(); }, 3000);
}
async function loadLogs() {
  const box = $("#logbox"); if (!box) return;
  const r = await api(`/api/logs?src=${$("#l-src").value}&n=${$("#l-n").value}`);
  if (view !== "logs" || !$("#logbox")) return;
  const near = box.scrollHeight - box.scrollTop - box.clientHeight < 60;
  box.innerHTML = (r.text ? r.text.split("\n").map(l => /error|failed|traceback|cannot|problem/i.test(l) ? `<span class="e">${esc(l)}</span>` : /warn|not found/i.test(l) ? `<span class="w">${esc(l)}</span>` : esc(l)).join("\n") : t("empty_log"));
  if (near) box.scrollTop = box.scrollHeight;
}

// -------------------------------------------------------------- settings
const GROUPS = [
  ["telegram", [["BOT_TOKEN", "secret"], ["CHAT_ID", "text"], ["TOPIC_ID", "text"], ["TOPIC_IN_ID", "text"], ["TOPIC_OUT_ID", "text"], ["TOPIC_ALERT_ID", "text"], ["CONTROL", "select:members,admins"], ["LANGUAGE", "select:en,ar"]]],
  ["messages", [["SENDERS", "text"], ["KEYWORDS", "text"], ["POLL_SECONDS", "number"], ["BACKFILL", "bool"]]],
  ["cards", [["SHOW_BALANCE", "bool"], ["SHOW_FEE", "bool"], ["SHOW_REF", "bool"], ["SHOW_RAW", "bool"], ["TODAY_TOTAL", "bool"], ["TODAY_SCOPE", "select:all,rail"], ["NOTIFY_START", "bool"], ["DAILY_REPORT", "time"], ["AUTO_BACKUP", "select:off,daily,weekly"]]],
  ["monitoring", [["HEALTHCHECK_URL", "text"]]]
];
const OPT_LABEL = {en:"en_", ar:"ar_", all:"all_rails", rail:"same_rail"};
function field(k, type, st) {
  const v = st.values[k] == null ? "" : st.values[k], h = I18N[lang]["h_" + k] ? `<p class="help">${t("h_" + k)}</p>` : "";
  if (type === "bool") return `<label class="chk"><input type="checkbox" data-s="${k}" ${v === "1" ? "checked" : ""}><span><b>${t("s_" + k)}</b>${h}</span></label>`;
  let input;
  if (type === "secret") input = `<input type="password" data-s="${k}" autocomplete="off" placeholder="${st.token_set ? "•••••• …" + esc(st.token_hint) + "  (" + t("saved").replace(".", "") + ")" : "123456:ABC…"}">`;
  else if (type.startsWith("select")) input = `<select data-s="${k}">${type.split(":")[1].split(",").map(o => `<option value="${o}" ${o === v ? "selected" : ""}>${esc(t(OPT_LABEL[o] || o))}</option>`).join("")}</select>`;
  else input = `<input data-s="${k}" value="${esc(v)}" ${type === "number" ? 'inputmode="numeric"' : type === "time" ? 'placeholder="22:00"' : ""}>`;
  return `<label>${t("s_" + k)}</label>${input}${h}<p class="help" data-err="${k}" style="color:var(--bad)"></p>`;
}
function presetChips(presets) {
  if (!presets || !presets.length) return "";
  return `<div style="margin-top:8px"><div class="small muted" style="margin-bottom:4px">${t("presets_label")}</div><div class="row">${presets.map(p => `<button class="btn sm" data-act="addpreset" data-senders="${esc((p.senders || []).join(","))}" data-kw="${esc((p.keywords || []).join(","))}">+ ${esc(lang === "ar" ? p.name_ar : p.name_en)}</button>`).join("")}</div></div>`;
}
async function vSettings() {
  const st = await api("/api/settings"); S.settings = st;
  if (view !== "settings") return;
  const net = st.network;
  $("#main").innerHTML = `
    <div class="card"><div class="row"><span class="grow muted small">${t("wiz_title")}</span><button class="btn sm" data-act="openwizard">${t("wiz_open")}</button></div></div>
    ${GROUPS.map(([g, fs]) => `<div class="card"><h2>${g === "telegram" ? t("telegram") : g === "messages" ? t("messages") : g === "cards" ? t("payments") : "🩺"}</h2>${fs.map(([k, ty]) => field(k, ty, st)).join("")}
      ${g === "messages" ? presetChips(st.presets) : ""}
      ${g === "telegram" ? `<div class="row" style="margin-top:10px"><button class="btn sm" data-act="testtoken">${t("test_token")}</button><button class="btn sm" data-act="tgcheck">${t("check_tg")}</button></div>` : ""}</div>`).join("")}
    <div class="card"><h2>${t("chats_seen")}</h2><p class="help" style="margin-top:0">${t("chats_help")}</p><div id="chats"></div><button class="btn sm" data-act="chatsrefresh" style="margin-top:8px">${t("refresh")}</button></div>
    <div style="position:sticky;bottom:calc(70px + env(safe-area-inset-bottom));padding:6px 0"><button class="btn primary" data-act="savesettings" style="width:100%;padding:13px">${t("save_restart")}</button></div>
    <div class="card"><h2>${t("dashboard")}</h2>
      <label style="margin-top:0">${t("change_pass")}</label><input id="pw-old" type="password" placeholder="${t("old_pass")}" autocomplete="current-password"><input id="pw-new" type="password" placeholder="${t("new_pass")}" style="margin-top:6px" autocomplete="new-password">
      <div class="row" style="margin-top:8px"><button class="btn sm" data-act="changepw">${t("save")}</button></div>
      <label class="chk" style="margin-top:16px"><input type="checkbox" id="net-lan" ${net.lan ? "checked" : ""}><span><b>${t("lan")}</b><p class="help">${t("lan_help")}</p></span></label>
      <label class="small">${t("port")}</label><input id="net-port" value="${net.port}" inputmode="numeric" style="max-width:120px">
      <div class="row" style="margin-top:8px"><button class="btn sm" data-act="applynet">${t("apply_restart")}</button></div>
      <p class="help">${t("open_at")}: <b>http://127.0.0.1:${net.port}</b>${net.lan && net.ips.length ? net.ips.map(ip => " · <b>http://" + esc(ip) + ":" + net.port + "</b>").join("") : ""}</p></div>
    <div class="card"><h2>${t("data")}</h2><div class="row"><a class="btn sm" href="/download/export.csv">${t("export")}</a><a class="btn sm" href="/download/backup.sqlite3">${t("backup")}</a><button class="btn sm danger" data-act="clearlogs">${t("clear_logs")}</button></div>
      <label style="margin-top:14px">${t("restore_bk")}</label><p class="help" style="margin:0 0 8px">${t("restore_help")}</p>
      <div class="row"><input type="file" id="bk-file" accept=".sqlite3,.db,application/octet-stream" class="grow"><button class="btn sm danger" data-act="restorebk">${t("restore_bk")}</button></div></div>`;
  loadChats();
}
async function showWizard(step) {
  view = "wizard"; clearInterval(timer);
  $$("nav button").forEach(b => b.classList.remove("on"));
  if (!wizData) {
    const st = await api("/api/settings");
    if (view !== "wizard") return;
    wizData = {
      BOT_TOKEN: "", CHAT_ID: st.values.CHAT_ID || "", TOPIC_ID: st.values.TOPIC_ID || "",
      LANGUAGE: st.values.LANGUAGE || lang, SENDERS: st.values.SENDERS || "VF-Cash,Vodafone,InstaPay",
      KEYWORDS: st.values.KEYWORDS || "", presets: st.presets || [], token_set: st.token_set, token_hint: st.token_hint
    };
  }
  wizStep = step || wizStep || 1;
  const d = wizData;
  let body = "";
  if (wizStep === 1) {
    body = `<h2>${t("wiz_s1")}</h2><p class="help">${t("wiz_s1_h")}</p>
      <label>${t("s_BOT_TOKEN")}</label><input id="w-tok" type="password" value="${esc(d.BOT_TOKEN)}" placeholder="${d.token_set ? "•••••• …" + esc(d.token_hint) : "123456:ABC…"}">
      <div class="row" style="margin-top:10px"><button class="btn sm" data-act="wiztesttok">${t("test_token")}</button><span class="grow"></span><button class="btn primary" data-act="wiznext">${t("wiz_next")}</button></div>`;
  } else if (wizStep === 2) {
    body = `<h2>${t("wiz_s2")}</h2><p class="help">${t("wiz_s2_h")}</p>
      <label>${t("s_CHAT_ID")}</label><input id="w-chat" value="${esc(d.CHAT_ID)}">
      <label>${t("s_TOPIC_ID")}</label><input id="w-topic" value="${esc(d.TOPIC_ID)}">
      <div id="w-chats" style="margin-top:10px"><p class="muted small">${t("wiz_wait")}</p></div>
      <div class="row" style="margin-top:12px"><button class="btn" data-act="wizback">${t("wiz_back")}</button><span class="grow"></span><button class="btn primary" data-act="wiznext">${t("wiz_next")}</button></div>`;
  } else if (wizStep === 3) {
    body = `<h2>${t("wiz_s3")}</h2><p class="help">${t("wiz_s3_h")}</p>
      <label>${t("s_LANGUAGE")}</label><select id="w-lang"><option value="en" ${d.LANGUAGE === "en" ? "selected" : ""}>English</option><option value="ar" ${d.LANGUAGE === "ar" ? "selected" : ""}>العربية</option></select>
      <label>${t("s_SENDERS")}</label><input id="w-senders" value="${esc(d.SENDERS)}">
      ${presetChips(d.presets)}
      <div class="row" style="margin-top:12px"><button class="btn" data-act="wizback">${t("wiz_back")}</button><span class="grow"></span><button class="btn primary" data-act="wiznext">${t("wiz_next")}</button></div>`;
  } else {
    body = `<h2>${t("wiz_s4")}</h2><p class="help">${t("wiz_s4_h")}</p>
      <div class="row" style="margin-top:10px"><button class="btn primary" data-act="wizsave">${t("wiz_step_save")}</button><button class="btn" data-act="tgcheck">${t("check_tg")}</button><button class="btn" data-act="tgdemo">${t("test_card")}</button></div>
      <div class="row" style="margin-top:14px"><button class="btn" data-act="wizback">${t("wiz_back")}</button><span class="grow"></span><button class="btn primary" data-act="wizfinish">${t("wiz_finish")}</button></div>`;
  }
  $("#main").innerHTML = `<div class="card"><div class="row" style="margin-bottom:8px"><b class="grow">${t("wiz_title")}</b><button class="btn sm" data-act="wizskip">${t("wiz_skip")}</button></div>${body}</div>`;
  if (wizStep === 2) {
    const pollChats = async () => {
      try {
        const r = await api("/api/chats");
        if (view !== "wizard" || wizStep !== 2 || !$("#w-chats")) return;
        const ids = Object.keys(r.chats || {});
        $("#w-chats").innerHTML = ids.length ? ids.map(id => {
          const c = r.chats[id];
          return `<div class="item"><b>${esc(c.title || id)}</b> <span class="chip">${esc(c.type || "")}</span><div class="row" style="margin-top:6px"><button class="btn sm" data-act="wizusechat" data-id="${esc(id)}" data-topic="">${c.type === "private" ? t("use_group") : t("use_general")}</button>${Object.keys(c.topics || {}).map(tid => `<button class="btn sm" data-act="wizusechat" data-id="${esc(id)}" data-topic="${esc(tid)}">${t("use_topic")} ${esc(tid)}${c.topics[tid] ? " · " + esc(c.topics[tid]) : ""}</button>`).join("")}</div></div>`;
        }).join("") : `<p class="muted small">${t("wiz_wait")}</p>`;
      } catch (e) {}
    };
    pollChats();
    timer = setInterval(pollChats, 3000);
  }
}
async function loadChats() {
  const r = await api("/api/chats"), el = $("#chats"); if (!el) return;
  const ids = Object.keys(r.chats || {});
  el.innerHTML = ids.length ? ids.map(id => { const c = r.chats[id]; return `<div class="item"><b>${esc(c.title || id)}</b> <span class="chip">${esc(c.type || "")}</span><div class="small muted" dir="ltr">${esc(id)}</div>
    <div class="row" style="margin-top:6px"><button class="btn sm" data-act="usechat" data-id="${esc(id)}" data-topic="">${c.type === "private" ? t("use_group") : t("use_general")}</button>
    ${Object.keys(c.topics || {}).map(tid => `<button class="btn sm" data-act="usechat" data-id="${esc(id)}" data-topic="${esc(tid)}">${t("use_topic")} ${esc(tid)}${c.topics[tid] ? " · " + esc(c.topics[tid]) : ""}</button>`).join("")}</div></div>`; }).join("") : `<p class="muted">${t("none_chats")}</p>`;
}

// --------------------------------------------------------------- actions
const ACT = {
  async login() { const r = await api("/api/login", {password: $("#pw").value}); if (r.ok) boot(); else $("#loginerr").textContent = r.error || t("wrongpass"); },
  async setup() { const r = await api("/api/setup", {password: $("#pw").value}); if (r.ok) boot(); else $("#loginerr").textContent = r.error || ""; },
  async logout() { await api("/api/logout", {}); boot(); },
  lang() { setLang(lang === "en" ? "ar" : "en"); boot(); },
  closeModal() { const cb = onCancel; onConfirm = null; onCancel = null; $("#modal").style.display = "none"; if (cb) cb(); },
  okModal() { const cb = onConfirm; onConfirm = null; onCancel = null; $("#modal").style.display = "none"; if (cb) cb(); },
  tab(b) { show(b.dataset.v); },
  async bot(b) { b.disabled = true; const r = await api("/api/bot/" + b.dataset.op, {}); toast(r.error || t("done")); setTimeout(vHome, 1200); },
  async tgdemo(b) { toast(t("working")); const r = await api("/api/telegram/demo", {}); modal(r.output || r.error || ""); },
  async tgreport(b) { toast(t("working")); const r = await api("/api/telegram/report", {}); modal(r.output || r.error || ""); },
  async tgcheck(b) { toast(t("working")); const r = await api("/api/telegram/check", {}); modal(r.output || r.error || ""); },
  async testtoken() { const v = $("[data-s=BOT_TOKEN]").value.trim(); const r = await api("/api/telegram/token", {token: v}); toast(r.ok ? t("tg_ok", {n: r.username}) : (r.error || t("tg_bad")), 5000); },
  morepay() { loadPayments(false); },
  moremsg() { loadMessages(false); },
  async paysave(b) {
    const box = b.closest("details"), v = {};
    $$("[data-f]", box).forEach(e => v[e.dataset.f] = e.value);
    const r = await api("/api/payments/" + b.dataset.id, {values: v});
    toast(r.error || t("saved")); if (!r.error) loadPayments(true);
  },
  async payvoid(b) { const r = await api("/api/payments/" + b.dataset.id, {values: {status: b.dataset.v === "1" ? "void" : "provisional"}}); toast(r.error || t("saved")); if (!r.error) loadPayments(true); },
  async payresend(b) { const r = await api("/api/payments/" + b.dataset.id + "/resend", {}); toast(r.error || t("done")); },
  async reconcile() { const r = await api("/api/reconcile", {rail: $("#rc-rail").value, amount: $("#rc-amt").value}); modal(r.output || r.error || ""); },
  mkind(b) { M.kind = b.dataset.k; $$(".filters .chip").forEach(c => c.classList.toggle("on", c === b)); loadMessages(true); },
  async reparse(b) { const r = await api("/api/messages/" + b.dataset.id + "/reparse", {}); toast(r.msg || r.error || "", 5000); if (r.ok) loadMessages(true); },
  async rulesave() { const r = await api("/api/rules", {rules: readRules(), restart: true}); toast(r.error || t("saved")); },
  async rulereset() { if (!await askConfirm(t("sure"))) return; $$("[data-rule]").forEach(e => e.value = (DEFAULTS[e.dataset.rule] || []).join("\n")); toast(t("done")); },
  async ruletest() {
    const r = await api("/api/rules/test", {rules: readRules(), text: $("#t-text").value, sender: $("#t-sender").value}), o = $("#t-out");
    if (r.error) { o.innerHTML = `<div class="alert a-bad" style="margin-top:10px">${esc(r.error)}</div>`; return; }
    if (r.hidden_code) o.innerHTML = `<div class="alert a-warn" style="margin-top:10px">${t("t_hidden")}</div>`;
    else if (!r.parsed) o.innerHTML = `<div class="alert a-warn" style="margin-top:10px">${t("t_none")}</div>`;
    else o.innerHTML = `<div class="alert a-ok" style="margin-top:10px">${t("t_kind")}: <b>${esc(r.parsed.kind)}</b> · ${esc(r.parsed.direction || "?")} · ${money(r.parsed.amount)}</div><h2>${t("t_card")}</h2><div class="preview">${tgHtml(r.card)}</div>`;
  },
  logrefresh() { loadLogs(); },
  async clearlogs() { if (!await askConfirm(t("sure"))) return; await api("/api/logs/clear", {}); toast(t("done")); },
  chatsrefresh() { loadChats(); },
  usechat(b) { $("[data-s=CHAT_ID]").value = b.dataset.id; $("[data-s=TOPIC_ID]").value = b.dataset.topic; toast(t("save_restart")); },
  async savesettings() {
    const v = {};
    $$("[data-s]").forEach(e => v[e.dataset.s] = e.type === "checkbox" ? (e.checked ? "1" : "0") : e.value.trim());
    $$("[data-err]").forEach(e => e.textContent = "");
    const r = await api("/api/settings", {values: v, restart: true});
    if (r.errors) { for (const k in r.errors) { const el = $(`[data-err=${k}]`); if (el) el.textContent = r.errors[k]; } toast(t("errors_fix")); return; }
    toast(r.error || t("saved")); if (!r.error) vSettings();
  },
  async changepw() { const r = await api("/api/password", {old: $("#pw-old").value, new: $("#pw-new").value}); toast(r.error || t("saved")); if (r.ok) { $("#pw-old").value = ""; $("#pw-new").value = ""; } },
  async applynet() { const r = await api("/api/network", {lan: $("#net-lan").checked, port: $("#net-port").value}); toast(r.error || t("done")); if (r.ok) setTimeout(() => { location.href = r.url || "/"; }, 2500); },
  addpreset(b) {
    const inp = $("[data-s=SENDERS]") || $("#w-senders"); if (!inp) return;
    const cur = inp.value.split(",").map(x => x.trim()).filter(Boolean);
    const add = (b.dataset.senders || "").split(",").map(x => x.trim()).filter(Boolean);
    add.forEach(s => { if (!cur.some(x => x.toLowerCase() === s.toLowerCase())) cur.push(s); });
    inp.value = cur.join(",");
    if (wizData && $("#w-senders")) wizData.SENDERS = inp.value;
    const kwInp = $("[data-s=KEYWORDS]");
    if (kwInp && b.dataset.kw) {
      const kcur = kwInp.value.split(",").map(x => x.trim()).filter(Boolean);
      b.dataset.kw.split(",").map(x => x.trim()).filter(Boolean).forEach(k => { if (!kcur.some(x => x.toLowerCase() === k.toLowerCase())) kcur.push(k); });
      kwInp.value = kcur.join(",");
    }
    toast(t("preset_added", {n: b.textContent.replace(/^\+\s*/, "")}));
  },
  async restorebk() {
    const f = $("#bk-file") && $("#bk-file").files && $("#bk-file").files[0];
    if (!f) { toast(t("restore_pick")); return; }
    if (!await askConfirm(t("restore_confirm"))) return;
    const b64 = await new Promise((res, rej) => { const fr = new FileReader(); fr.onload = () => res(String(fr.result).split(",")[1] || ""); fr.onerror = rej; fr.readAsDataURL(f); });
    const r = await api("/api/backup/restore", {data: b64});
    toast(r.error || t("restore_ok"), 4500);
  },
  openwizard() { wizData = null; showWizard(1); },
  wizskip() { wizSkipped = true; show("home"); },
  async wiztesttok() {
    const v = $("#w-tok").value.trim(); if (v) wizData.BOT_TOKEN = v;
    const r = await api("/api/telegram/token", {token: v});
    toast(r.ok ? t("tg_ok", {n: r.username}) : (r.error || t("tg_bad")), 5000);
    if (r.ok && v) await api("/api/settings", {values: {BOT_TOKEN: v}, restart: true});
  },
  wizusechat(b) { wizData.CHAT_ID = b.dataset.id; wizData.TOPIC_ID = b.dataset.topic; $("#w-chat").value = wizData.CHAT_ID; $("#w-topic").value = wizData.TOPIC_ID; },
  wizback() { showWizard(Math.max(1, wizStep - 1)); },
  async wiznext() {
    if (wizStep === 1 && $("#w-tok")) {
      wizData.BOT_TOKEN = $("#w-tok").value.trim();
      if (wizData.BOT_TOKEN) await api("/api/settings", {values: {BOT_TOKEN: wizData.BOT_TOKEN}, restart: true});
    } else if (wizStep === 2 && $("#w-chat")) {
      wizData.CHAT_ID = $("#w-chat").value.trim(); wizData.TOPIC_ID = $("#w-topic").value.trim();
    } else if (wizStep === 3 && $("#w-lang")) {
      wizData.LANGUAGE = $("#w-lang").value; wizData.SENDERS = $("#w-senders").value.trim();
    }
    showWizard(Math.min(4, wizStep + 1));
  },
  async wizsave() {
    const v = {CHAT_ID: wizData.CHAT_ID, TOPIC_ID: wizData.TOPIC_ID, LANGUAGE: wizData.LANGUAGE, SENDERS: wizData.SENDERS};
    if (wizData.BOT_TOKEN) v.BOT_TOKEN = wizData.BOT_TOKEN;
    const r = await api("/api/settings", {values: v, restart: true});
    toast(r.errors ? JSON.stringify(r.errors) : (r.error || t("saved")), 4000);
  },
  wizfinish() { wizSkipped = true; show("home"); }
};
document.addEventListener("click", e => { const b = e.target.closest("[data-act]"); if (b && ACT[b.dataset.act]) { e.preventDefault(); ACT[b.dataset.act](b); } });
boot();
</script>
</body>
</html>
__PI_UI_HTML__
cd "$APP"
[ -f rules.json ] || "$PY" bot.py --rules-default > rules.json
[ -f .env ] || { : > .env; }
chmod 600 .env

say "4/5 Setting up start at boot"
mkdir -p "$HOME/.termux/boot"
cat > "$HOME/.termux/boot/payment-inbox.sh" <<EOF
#!/data/data/com.termux/files/usr/bin/sh
termux-wake-lock
cd "$APP"
while true; do "$PY" manager.py > /dev/null 2>&1; sleep 5; done
EOF
chmod +x "$HOME/.termux/boot/payment-inbox.sh"

if [ "$NO_START" = 1 ]; then
  say "Installed. Not started (--no-start)."; exit 0
fi
say "5/5 Starting"
command -v termux-wake-lock >/dev/null 2>&1 && termux-wake-lock || true
nohup sh "$HOME/.termux/boot/payment-inbox.sh" > /dev/null 2>&1 &
sleep 3
PORT="$("$PY" -c "import json;print(json.load(open('dashboard.json'))['port'])" 2>/dev/null || echo 8080)"
URL="http://127.0.0.1:$PORT"
cat <<MSG

Payment Inbox is running.

  Dashboard:  $URL
  (open it in the phone's browser; the first time you create a password)

Next:
  1. In the dashboard open Settings and paste your bot token.
  2. Add the bot to your group, send /start@YourBotName inside the topic,
     then pick the group under "Chats seen" and press Save.
  3. Settings, Apps, Termux, Battery: choose Unrestricted (also Termux:API and Termux:Boot).
  4. Open the Termux:Boot app once so Android allows start at boot.

To update later: run this installer again.
MSG
command -v termux-open-url >/dev/null 2>&1 && termux-open-url "$URL" || true
