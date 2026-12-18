// Smoke test of the dashboard UI in a fake browser (jsdom). No layout, but it runs the real page script,
// logs in, opens every tab and fails on any uncaught error or missing content.
// Usage: node tests/ui_smoke.js http://127.0.0.1:8080 <password>
const { JSDOM, VirtualConsole } = require("jsdom");
const BASE = process.argv[2], PASSWORD = process.argv[3];
let cookie = "", failures = 0;
const errors = [];

const sleep = ms => new Promise(r => setTimeout(r, ms));
const check = (name, cond, extra) => { console.log((cond ? "PASS " : "FAIL ") + name + (!cond && extra ? "  | " + extra : "")); if (!cond) failures++; };

async function cookieFetch(url, opts = {}) {
  const headers = Object.assign({}, opts.headers || {});
  if (cookie) headers.Cookie = cookie;
  const res = await fetch(new URL(url, BASE), Object.assign({}, opts, { headers, redirect: "manual" }));
  for (const c of (res.headers.getSetCookie ? res.headers.getSetCookie() : [])) {
    const pair = c.split(";")[0];
    cookie = /=\s*$/.test(pair) ? "" : pair;
  }
  return res;
}

async function main() {
  const html = await (await cookieFetch("/")).text();
  const vc = new VirtualConsole();
  vc.on("jsdomError", e => errors.push("jsdomError: " + e.message));
  vc.on("error", (...a) => errors.push("console.error: " + a.join(" ")));
  const dom = new JSDOM(html, {
    url: BASE + "/", runScripts: "dangerously", pretendToBeVisual: true, virtualConsole: vc,
    beforeParse(w) { w.fetch = cookieFetch; w.scrollTo = () => {}; w.confirm = () => true; }
  });
  const w = dom.window, d = w.document;
  w.addEventListener("error", e => errors.push("uncaught: " + e.message));
  w.addEventListener("unhandledrejection", e => errors.push("unhandled rejection: " + e.reason));
  const until = async (fn, ms = 6000) => { const t = Date.now(); while (Date.now() - t < ms) { try { if (fn()) return true; } catch (e) {} await sleep(100); } return false; };
  const click = sel => { const el = d.querySelector(sel); if (!el) throw new Error("no element " + sel); el.dispatchEvent(new w.MouseEvent("click", { bubbles: true })); };
  const text = () => d.body.textContent;

  // login
  check("login screen shown", await until(() => d.querySelector("#pw")));
  d.querySelector("#pw").value = PASSWORD; click("[data-act=login]");
  check("logged in, 6 tabs", await until(() => d.querySelectorAll("nav button").length === 6));

  const tab = async (v, ready, label) => {
    click(`nav button[data-v=${v}]`);
    check(label, await until(ready, 8000), text().slice(0, 120));
  };
  check("home: status pill + today card", await until(() => d.querySelector(".pill") && /Today/.test(text())));
  await tab("payments", () => /250\.00/.test(d.querySelector("#plist") ? d.querySelector("#plist").textContent : ""), "payments: lists the 250.00 payment");
  await tab("messages", () => d.querySelectorAll("#mlist .item").length >= 1, "messages: lists stored SMS");
  click("[data-act=mkind][data-k=skip]");
  check("messages: hidden-codes filter works", await until(() => /hidden: looks like a security code/.test(d.querySelector("#mlist").textContent)));
  await tab("rules", () => d.querySelectorAll("textarea[data-rule]").length === 11, "rules: 11 editable lists");
  d.querySelector("#t-text").value = "تم استلام مبلغ 40 جنيه من 01011112222"; d.querySelector("#t-sender").value = "VF-Cash"; click("[data-act=ruletest]");
  check("rules: test shows a card preview", await until(() => /Card preview/.test(d.querySelector("#t-out").textContent) && /40\.00/.test(d.querySelector("#t-out").textContent)));
  await tab("logs", () => d.querySelector("#logbox") && d.querySelector("#logbox").textContent.length > 5, "logs: shows the bot log");
  await tab("settings", () => d.querySelector("[data-s=CHAT_ID]") && d.querySelector("[data-s=CHAT_ID]").value === "-100849811129", "settings: group id loaded");
  check("settings: topic id loaded", d.querySelector("[data-s=TOPIC_ID]").value === "37073");
  check("settings: token field is empty and masked", d.querySelector("[data-s=BOT_TOKEN]").value === "" && d.querySelector("[data-s=BOT_TOKEN]").placeholder.includes("cdef"));
  check("settings: chats seen offers the group + topic", await until(() => /Charity Team/.test(d.querySelector("#chats").textContent) && /37073/.test(d.querySelector("#chats").textContent)));
  click("[data-act=usechat][data-topic='37073']");
  check("settings: 'Use this topic' fills the fields", d.querySelector("[data-s=CHAT_ID]").value === "-100849811129" && d.querySelector("[data-s=TOPIC_ID]").value === "37073");
  check("settings: save button present", !!d.querySelector("[data-act=savesettings]"));
  click("[data-act=openwizard]");
  check("wizard: opens step 1", await until(() => d.querySelector("[data-act=wizskip]") && /Step 1 of 4/.test(d.querySelector("#main").textContent)));
  click("[data-act=wizskip]");
  check("wizard: skip returns home", await until(() => d.querySelector("#main") && /Today/.test(d.querySelector("#main").textContent)));

  // Arabic + RTL
  click("[data-act=lang]");
  check("Arabic switches to RTL", await until(() => d.documentElement.dir === "rtl" && /الرئيسية/.test(d.querySelector("nav").textContent)));
  click("nav button[data-v=home]");
  check("Arabic home renders", await until(() => /اليوم/.test(text())));
  click("[data-act=lang]");
  await until(() => d.documentElement.dir === "ltr");

  // logout
  click("[data-act=logout]");
  check("logout returns to the login screen", await until(() => d.querySelector("#pw")));

  check("no script errors", errors.length === 0, errors.slice(0, 3).join(" ; "));
  w.close();
  console.log(failures ? "UI SMOKE FAILED: " + failures : "UI SMOKE PASSED");
  process.exit(failures ? 1 : 0);
}
main().catch(e => { console.log("FAIL harness error: " + e.stack); process.exit(1); });
