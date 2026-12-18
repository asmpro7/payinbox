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
