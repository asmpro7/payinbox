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
