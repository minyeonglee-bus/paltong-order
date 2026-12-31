// 🤖 빨통 주문 사이트 채팅 AI 응대 (사장님 12/2)
// DB 트리거 chat_ai_hook 이 손님 메시지마다 호출 (x-hook-secret = shop_secrets.ai_hook_secret).
// - 8초 기다렸다가 그 사이 손님이 또 쓰거나 직원이 답했으면 넘어감 (마지막 메시지에만 한 번 답장)
// - 쉬운 질문은 바로 답장, 판단이 필요한 건 "직원에게 전달" + 직원 푸시 + 그 채팅 2시간 AI 멈춤
// - 가게 정보(영업·배달비·FAQ·메뉴·품절)와 손님 주문 상태만 근거로 답함
// - 🛵 12/3: "얼마나 걸려요?" → 배송 중이면 기사앱 GPS로 도착 예상, 기사 신호 없으면 직원에게 넘김 (eta.ts)
// - 🤫 12/13: 손님이 "네"·"감사합니다"처럼 대답만 하면 답장 안 함 · 이미 보낸 안내(출발·도착 등)는 다시 말하지 않음
// - 💱 12/13: "한화·한국돈·원화·계좌이체" 들어가면 AI 없이 바로 FAQ의 GLN 안내 (계좌이체 불가 + 방법) — 채팅방당 한 번 (12/30: 카카오페이·토스·네이버페이·삼성페이도 · 안내는 토스페이 GLN + 네이버페이 포인트 선물, 원화 금액 자동 krw.ts)
// 필요: Edge Function secret ANTHROPIC_API_KEY (선택: ANTHROPIC_CHAT_MODEL)
import { createClient } from "jsr:@supabase/supabase-js@2";
import { DK_NOTE, HANGUL, SYSTEM, cookingAhead, cookingNote, deliveryCtx, deliveryNote, earlierStop, enforceEta, enforceQuote, feeTable, init, isAck, isKrwAsk, isLinkTrouble, isRouteAsk, json, krwFaq, krwView, linkHelp, loadMenu, log, orderSummary, pointsLine, pointsNote, receivedAnswer, riderEta, routeAsk, routeHelp, routeText, sha, staffRoomTime, storeInfoText, tagged, togetherDk, togetherWeb, untag } from "./info.ts";

const sb = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);
const MODEL = Deno.env.get("ANTHROPIC_CHAT_MODEL") || "claude-haiku-5-5";
const WAIT_MS = 8000;
init(sb);
const sleep = (ms: number) => new Promise((r) => setTimeout(r, ms));

async function callClaude(key: string, system: string, user: string) {
  const r = await fetch("https://api.anthropic.com/v1/messages", {
    method: "POST",
    headers: { "x-api-key": key, "anthropic-version": "2023-06-01", "content-type": "application/json" },
    body: JSON.stringify({ model: MODEL, max_tokens: 3000, system, messages: [{ role: "user", content: user }] }),
  });
  const d = await r.json();
  if (!r.ok) throw new Error(`anthropic ${r.status}: ${JSON.stringify(d).slice(0, 300)}`);
  const text = (d.content || []).map((c: any) => c.text || "").join("");
  const m = text.match(/\{[\s\S]*\}/);
  if (!m) throw new Error("no json: " + text.slice(0, 200));
  return { out: JSON.parse(m[0]), usage: d.usage || {} };
}

// ANTHROPIC_API_KEY 값이 진짜 키(sk-ant-)가 아니면, 값이 sk-ant- 로 시작하는 다른 비밀값을 씀 (12/2 이름이 어긋나게 저장된 경우 대비)
function anthropicKey() {
  const envKey = (Deno.env.get("ANTHROPIC_API_KEY") || "").trim();
  return /^sk-ant-/.test(envKey) ? envKey
    : (Object.values(Deno.env.toObject()).map((v) => String(v).trim()).find((v) => /^sk-ant-/.test(v)) || "");
}
// 🛵 배달K 모드: 확장 프로그램이 읽은 대화 → 답장 (보내기는 확장 프로그램이)
async function handleDk(req: Request, dk: any) {
  const { data: cfg } = await sb.from("dk_inbox_cfg").select("key").eq("id", 1).single();
  if (!cfg?.key || req.headers.get("x-dk-key") !== cfg.key) return json({ error: "forbidden" }, 403);
  const { data: st } = await sb.from("shop_settings").select("*").eq("id", 1).single();
  if (!st?.ai_dk_enabled && !dk.test) return json({ disabled: true });

  const ref = String(dk.ref || "").replace(/\D/g, "");
  const kind = dk.kind === "orders" ? "orders" : "questions";
  const msgs = (Array.isArray(dk.messages) ? dk.messages : []).slice(-16)
    .map((m: any) => ({ side: m.side === "store" ? "store" : "cust", text: untag(m.text).slice(0, 600), tr: untag(m.tr).slice(0, 600), img: !!m.img }));
  const last = msgs[msgs.length - 1];
  if (!ref || !last || last.side !== "cust") return json({ skip: "not customer" });
  if (last.img || !last.text.trim()) return json({ skip: "photo" });

  const sig = await sha(`${ref}|${msgs.filter((m: any) => m.side === "cust").length}|${last.text}`);
  const { data: state } = await sb.from("ai_dk_state").select("*").eq("ref", ref).maybeSingle();
  if (!dk.test && state?.paused_until && new Date(state.paused_until) > new Date()) return json({ skip: "paused" });
  if (!dk.test && state?.last_sig === sig) return json({ skip: "done" });
  if (kind === "orders" && !dk.test) {   // 🤝 "근처 배달과 함께 괜찮으실까요?" 답 (사장님 12/31)
    const r = await togetherDk(dk, ref, msgs, sig, state);
    if (r) return r;
  }
  // 📦 예외: "받으셨을까요?" → "네/받았습니다" 면 등록된 방에 정해 둔 문구 한 번 (사장님 12/30, receivedhelp.ts)
  if (!dk.test && receivedAnswer(msgs)) {
    const now = new Date().toISOString();
    if (dk.dry) {
      const { data: r } = await sb.from("dk_received_replies").select("body").eq("ref", ref).is("used_at", null).gt("expires_at", now).maybeSingle();
      if (r) return json({ dry: true, reply: tagged("🤖 " + r.body), why: "받음 확인 안내" });
    } else {
      const { data: r } = await sb.from("dk_received_replies").update({ used_at: now }).eq("ref", ref).is("used_at", null).gt("expires_at", now).select("body").maybeSingle();
      if (r) {
        await sb.from("ai_dk_state").upsert({ ref, last_sig: sig, replied_at: now, paused_until: state?.paused_until ?? null, updated_at: now });
        await log({ dk_ref: ref, action: "replied", reason: "📦 받음 확인 → 웹사이트 안내 (자동)" });
        return json({ reply: tagged("🤖 " + r.body), handoff: false, reason: "받음 확인 안내" });
      }
    }
  }
  // 직원이 이 방에서 직접 답한 적이 있으면 (🤖·배달K 자동 안내 말고) AI는 빠짐 (사장님 12/2)
  const staffMsg = msgs.filter((m: any) => m.side === "store" && (m.img || !/^(🤖|🔔|📞|📩|📋|🍳|🚚|💁|🛵|빨통 배달 위치 확인|문의를 종료)/.test(m.text))).pop();
  // 🔗 예외: "링크가 안 눌려요" → 복사해서 열어 달라는 정해진 안내 (사장님 12/24, linkhelp.ts)
  if (!dk.test && kind === "orders" && msgs.some(isLinkTrouble)) {
    const r = await linkHelp(dk, ref, msgs, sig, state);
    if (r) return r;
  }
  // 🗺 예외: "다른 데로 가요" → 묶음 배달 설명 (사장님 12/25, routehelp.ts)
  if (!dk.test && kind === "orders" && msgs.some(isRouteAsk)) {
    const r = await routeHelp(dk, ref, msgs, sig, state);
    if (r) return r;
  }
  // ⏱ 예외: 시간 질문에 직원이 약 30초 답이 없으면 그 질문에만 정해진 시간 안내 (사장님 12/23, staffroom.ts)
  if (!dk.test && staffMsg) return await staffRoomTime(dk, ref, kind, msgs, sig, state);
  if (isAck(last.text)) {   // 🤫 "네"·"감사합니다" 등 대답만 → 답장 안 함 (사장님 12/13)
    if (!dk.test) await sb.from("ai_dk_state").upsert({ ref, last_sig: sig, replied_at: null, paused_until: state?.paused_until ?? null, updated_at: new Date().toISOString() });
    await log({ dk_ref: ref, action: "skipped", reason: "ack" });
    return json({ reply: null, skip: "ack" });
  }

  // 💱 한국돈·계좌이체 문의 → GLN 안내 바로 (이 방에서 안 보냈으면) + 직원이 QR 보내게 알림
  const krw = isKrwAsk(`${last.text} ${last.tr}`) ? krwFaq(st) : null;
  if (krw && !msgs.some((m: any) => m.side === "store" && /GLN/.test(m.text))) {
    const isKo = HANGUL.test(last.text);
    const own = kind === "orders" ? (await sb.rpc("dk_find_order", { p_dk: ref })).data : null;
    const faq = krwFaq(krwView(st, own, last.text)) || krw, amt = pointsLine(st, own, last.text);   // 💰 이 주문의 원화 금액, 한도 이상이면 토스페이만 (사장님 12/30)
    const reply = (isKo ? faq.ko + amt.ko : faq.en + amt.en) + (isKo ? "\n\n가게 결제 QR은 직원이 바로 보내드릴게요 🙏" : "\n\nA staff member will send our payment QR right away 🙏");
    if (!dk.test) {
      await sb.from("ai_dk_state").upsert({ ref, last_sig: sig, replied_at: new Date().toISOString(), paused_until: state?.paused_until ?? null, updated_at: new Date().toISOString() });
      try { await sb.rpc("push_send", { p_title: "💱 배달K 한국돈 결제 — 토스용 QR 보내주세요", p_body: `#${ref} ${dk.name || ""}: ${last.text.slice(0, 60)}`, p_tag: "aidk-" + ref, p_kind: "msg" }); } catch (_) { /* 무시 */ }
    }
    await log({ dk_ref: ref, action: "handoff", reason: "💱 한국돈 결제 → GLN 안내 (자동)" });
    return json({ reply: tagged("🤖 " + reply), handoff: true, reason: "💱 한국돈 결제 — 가게 QR 보내기" });
  }

  // 📞 손님이 보낸 필리핀 번호는 주문 메모에 저장 (기사님이 보게)
  const ph = (last.text.match(/(\+?63[\s.-]?9|09)\d{2}[\s.-]?\d{3}[\s.-]?\d{4}/) || [])[0];
  let orderText = kind === "questions" ? "This is a DeliveryK inquiry (no order yet)." : `DeliveryK order #${ref} (not found in the store app).`;
  let eta = null as Awaited<ReturnType<typeof riderEta>>;
  let own: any = null;
  if (kind === "orders") {
    const { data: o } = await sb.rpc("dk_find_order", { p_dk: ref });
    if (o && o.id) {
      own = o;
      orderText = `DeliveryK order #${ref}\n` + orderSummary(o);
      eta = await riderEta(sb, o);
      if (eta) orderText += "\n" + eta.text;
      if (ph && !dk.test && !String(o.memo || "").includes(ph)) {
        await sb.from("orders").update({ memo: `${o.memo || ""} / 📞 손님 필리핀 번호 ${ph}`.replace(/^ \/ /, ""), updated_at: new Date().toISOString() }).eq("id", o.id);
        orderText += `\nThe customer just sent their Philippine number ${ph}; it was saved for the rider.`;
      }
    }
  }
  const ahead = await cookingAhead(own);
  orderText += cookingNote(own, ahead) + pointsNote(st, own, last.text);
  const deliv = kind === "questions" ? await deliveryCtx(sb, st, msgs) : null;   // 🛵 배달 문의·주소 → 배달비 계산 (사장님 12/30, delivery.ts)
  orderText += deliveryNote(deliv);
  const convo = msgs.map((m: any) => `${m.side === "cust" ? "CUSTOMER" : "STORE"}: ${m.img ? "[photo]" : m.text}${m.tr && m.tr !== m.text ? ` (translation: ${m.tr})` : ""}`).join("\n");
  const dkNotes = st?.ai_dk_notes ? `\nDeliveryK notes from the owner: ${st.ai_dk_notes}` : "\nDeliveryK notes from the owner: (none)";
  const user = `STORE INFO\n${storeInfoText(krwView(st, own, last.text), ahead, own).replace(/\nDelivery zones:[^\n]*/, "")}\n${feeTable(st)}${dkNotes}\n\nMENU\n${await loadMenu()}\n\nORDER\n${orderText}\n\nCHAT SO FAR (oldest first; reply to the latest CUSTOMER message)\n<chat>\n${convo}\n</chat>`;
  if (dk.dry) return json({ user });

  const key = anthropicKey();
  if (!key) return json({ error: "no key" }, 500);
  try {
    const r = await callClaude(key, SYSTEM + "\n" + DK_NOTE, user);
    const usage = r.usage;
    const out = enforceQuote(deliv, enforceEta(eta, `${last.text} ${last.tr}`, r.out));   // 🛵 기사 신호 없이 시간 물으면 직원에게
    if ((out.silent === true || out.silent === "true") && out.handoff !== true && out.request !== true) {   // 🤫 대답만 한 메시지 (사장님 12/13)
      if (!dk.test) await sb.from("ai_dk_state").upsert({ ref, last_sig: sig, replied_at: null, paused_until: state?.paused_until ?? null, updated_at: new Date().toISOString() });
      await log({ dk_ref: ref, action: "skipped", reason: "ack (ai)", model: MODEL, in_tokens: usage.input_tokens, out_tokens: usage.output_tokens });
      return json({ reply: null, skip: "ack" });
    }
    if (out.request === true || out.request === "true" || !String(out.reply_ko || out.reply || out.reply_en || "").trim()) {   // 🙋 "~주세요" 요청은 AI가 답하지 않고 직원에게만 알림 (사장님 12/2)
      if (!dk.test) {
        await sb.from("ai_dk_state").upsert({ ref, last_sig: sig, replied_at: null, paused_until: state?.paused_until ?? null, updated_at: new Date().toISOString() });
        try { await sb.rpc("push_send", { p_title: "🙋 배달K 손님 요청 — 직원 답장 필요", p_body: `#${ref} ${dk.name || ""}: ${last.text.slice(0, 80)}`, p_tag: "aidk-" + ref, p_kind: "msg" }); } catch (_) { /* 무시 */ }
      }
      await log({ dk_ref: ref, action: "request", reason: out.reason || null, model: MODEL, in_tokens: usage.input_tokens, out_tokens: usage.output_tokens });
      return json({ reply: null, request: true, reason: out.reason || null });
    }
    const ko = String(out.reply_ko || out.reply || "").trim(), other = String(out.reply_en || "").trim();
    const isKo = HANGUL.test(last.text) || (!!deliv && msgs.some((m: any) => m.side === "cust" && HANGUL.test(m.text)));   // 한국어로 묻고 영어 주소만 보낸 손님은 한국어로
    const reply = isKo || !other ? ko : other;
    if (!reply) throw new Error("empty reply");
    const handoff = !!out.handoff;
    if (!dk.test) {
      await sb.from("ai_dk_state").upsert({ ref, last_sig: sig, replied_at: new Date().toISOString(),
        paused_until: state?.paused_until ?? null, updated_at: new Date().toISOString() });
      if (handoff) {
        try { await sb.rpc("push_send", { p_title: "🙋 배달K 채팅 — 직원 확인 필요", p_body: `#${ref} ${dk.name || ""}: ${last.text.slice(0, 60)}${out.reason ? " · " + out.reason : ""}`, p_tag: "aidk-" + ref, p_kind: "msg" }); } catch (_) { /* 푸시 실패해도 답장은 유지 */ }
      }
    }
    await log({ dk_ref: ref, action: handoff ? "handoff" : "replied", reason: out.reason || null, model: MODEL, in_tokens: usage.input_tokens, out_tokens: usage.output_tokens });
    return json({ reply: tagged("🤖 " + reply), handoff, reason: out.reason || null, eta: eta?.mode || null });
  } catch (e) {
    await log({ dk_ref: ref, action: "error", reason: String(e).slice(0, 500), model: MODEL });
    return json({ error: String(e) }, 500);
  }
}

Deno.serve(async (req) => {
  if (req.method !== "POST") return json({ error: "POST only" }, 405);
  let body: any = {};
  try { body = await req.json(); } catch { return json({ error: "bad json" }, 400); }
  if (body.dk) return await handleDk(req, body.dk);   // 🛵 배달K 채팅 (확장 프로그램)
  const { msg_id, thread_id, dry, test } = body;   // test = 사장님 테스트 (켜짐 여부·대기·직원 푸시 무시)

  const { data: sec } = await sb.from("shop_secrets").select("ai_hook_secret").eq("id", 1).single();
  if (!sec?.ai_hook_secret || req.headers.get("x-hook-secret") !== sec.ai_hook_secret) return json({ error: "forbidden" }, 403);
  if (!msg_id || !thread_id) return json({ error: "msg_id, thread_id required" }, 400);

  if (!dry && !test) await sleep(WAIT_MS);

  const { data: msgs } = await sb.from("chat_messages").select("id, sender, body, body_en, image, created_at, ai")
    .eq("thread_id", thread_id).order("id", { ascending: false }).limit(24);
  const last = msgs?.[0];
  if (!last || last.id !== msg_id || last.sender !== "cust") { await log({ thread_id, msg_id, action: "skipped", reason: "newer message" }); return json({ skipped: "newer message" }); }
  if (last.image || /^📷/.test(last.body || "")) { await log({ thread_id, msg_id, action: "skipped", reason: "photo" }); return json({ skipped: "photo" }); }
  if (!dry && !test) {   // 🤝 "근처 배달과 함께 괜찮으실까요?" 답 (사장님 12/31)
    const r = await togetherWeb(thread_id, msg_id, msgs || []);
    if (r) return r;
  }
  if (!dry && !test && isAck(last.body || "")) { await log({ thread_id, msg_id, action: "skipped", reason: "ack" }); return json({ skipped: "ack" }); }   // 🤫 사장님 12/13

  const { data: th } = await sb.from("chat_threads").select("*").eq("id", thread_id).single();
  if (!th || th.status === "closed") return json({ skipped: "closed" });
  if (th.ai_paused_until && new Date(th.ai_paused_until) > new Date()) { await log({ thread_id, msg_id, action: "skipped", reason: "paused" }); return json({ skipped: "paused" }); }

  const { data: st } = await sb.from("shop_settings").select("*").eq("id", 1).single();
  if (!st?.ai_chat_enabled && !dry && !test) return json({ skipped: "disabled" });

  // 💱 한국돈·계좌이체 문의 → GLN 안내 바로 (이 채팅에 아직 안 보냈으면)
  const krw = isKrwAsk(`${last.body || ""} ${last.body_en || ""}`) ? krwFaq(st) : null;
  if (krw && !dry && !(msgs || []).some((m: any) => m.sender !== "cust" && /GLN/.test(m.body || ""))) {
    const { data: o } = th.order_id ? await sb.from("orders").select("*").eq("id", th.order_id).single() : { data: null };
    const faq = krwFaq(krwView(st, o, last.body || "")) || krw, amt = pointsLine(st, o, last.body || "");
    const ko = faq.ko + amt.ko + "\n\n결제 QR은 주문 화면에서 결제 방법을 고르면 나와요 🙏";
    const en = faq.en + amt.en + "\n\nOur payment QR appears on your order page after you choose the payment method 🙏";
    await sb.from("chat_messages").insert({ thread_id, sender: "bot", ai: true, body: "🤖 " + ko, body_en: "🤖 " + en });
    await sb.from("chat_threads").update({ last_at: new Date().toISOString(), last_preview: ("🤖 " + ko).slice(0, 80), cust_unread: (th.cust_unread || 0) + 1 }).eq("id", thread_id);
    await log({ thread_id, msg_id, action: "replied", reason: "💱 한국돈 결제 → GLN 안내 (자동)" });
    return json({ ok: true, handoff: false, reply: ko, reply_en: en, reason: "krw" });
  }

  // 🗺 "다른 데로 가요" → 묶음 배달 설명 바로 (사장님 12/25, routehelp.ts)
  if (th.order_id && !dry && isRouteAsk({ side: "cust", text: last.body || "", tr: last.body_en || "" })) {
    const seen = [...(msgs || [])].reverse().map((m: any) => ({ side: m.sender === "cust" ? "cust" : "store", text: m.body || "", tr: m.body_en || "", img: !!m.image }));
    const { data: o } = await sb.from("orders").select("*").eq("id", th.order_id).single();
    if (routeAsk(seen, isAck) && await earlierStop(sb, o)) {
      const { ko, en } = routeText();
      await sb.from("chat_messages").insert({ thread_id, sender: "bot", ai: true, body: "🤖 " + ko, body_en: "🤖 " + en });
      await sb.from("chat_threads").update({ last_at: new Date().toISOString(), last_preview: ("🤖 " + ko).slice(0, 80), cust_unread: (th.cust_unread || 0) + 1 }).eq("id", thread_id);
      await log({ thread_id, msg_id, action: "replied", reason: "🗺 다른 목적지 문의 → 묶음 배달 안내 (자동)" });
      return json({ ok: true, handoff: false, reply: ko, reply_en: en, reason: "route" });
    }
  }

  const menu = await loadMenu();

  let orderText = "This chat is a general inquiry (no order attached).";
  let eta = null as Awaited<ReturnType<typeof riderEta>>;
  let own: any = null;
  if (th.order_id) {
    const { data: o } = await sb.from("orders").select("*").eq("id", th.order_id).single();
    if (o) {
      own = o;
      orderText = orderSummary(o) + (o.admin_note ? `\nStore note to customer: ${o.admin_note}` : "");
      eta = await riderEta(sb, o);
      if (eta) orderText += "\n" + eta.text;
    }
  }
  const ahead = await cookingAhead(own);
  orderText += cookingNote(own, ahead) + pointsNote(st, own, last.body || "");
  const storeInfo = storeInfoText(krwView(st, own, last.body || ""), ahead, own);

  const convo = [...(msgs || [])].reverse().slice(-16).map((m: any) =>
    `${m.sender === "cust" ? "CUSTOMER" : m.sender === "admin" ? "STAFF" : "STORE BOT"}: ${(m.body || "").slice(0, 600)}`).join("\n");
  const user = `STORE INFO\n${storeInfo}\n\nMENU\n${menu}\n\nORDER\n${orderText}\n\nCHAT SO FAR (oldest first; reply to the latest CUSTOMER message)\n<chat>\n${convo}\n</chat>`;

  if (dry) return json({ model: MODEL, system: SYSTEM, user });

  const key = anthropicKey();
  if (!key) { await log({ thread_id, msg_id, action: "error", reason: "ANTHROPIC_API_KEY missing" }); return json({ error: "no key" }, 500); }

  try {
    const r = await callClaude(key, SYSTEM, user);
    const usage = r.usage;
    const out = enforceEta(eta, `${last.body || ""} ${last.body_en || ""}`, r.out);   // 🛵 기사 신호 없이 시간 물으면 직원에게
    if ((out.silent === true || out.silent === "true") && out.handoff !== true) {   // 🤫 대답만 한 메시지 (사장님 12/13)
      await log({ thread_id, msg_id, action: "skipped", reason: "ack (ai)", model: MODEL, in_tokens: usage.input_tokens, out_tokens: usage.output_tokens });
      return json({ skipped: "ack" });
    }
    // 기다리는 동안 직원이 답했으면 보내지 않음
    const { data: newer } = await sb.from("chat_messages").select("id").eq("thread_id", thread_id).gt("id", msg_id).limit(1);
    if (newer?.length) { await log({ thread_id, msg_id, action: "skipped", reason: "staff replied meanwhile", model: MODEL }); return json({ skipped: "newer" }); }

    const reply = String(out.reply_ko || out.reply || "").trim();   // 한국어가 먼저 (사장님 12/2)
    if (!reply) throw new Error("empty reply");
    const handoff = !!out.handoff;
    await sb.from("chat_messages").insert({
      thread_id, sender: "bot", ai: true,
      body: "🤖 " + reply,
      body_en: String(out.reply_en || "").trim() ? "🤖 " + String(out.reply_en).trim() : null,
    });
    const upd: Record<string, unknown> = { last_at: new Date().toISOString(), last_preview: ("🤖 " + reply).slice(0, 80), cust_unread: (th.cust_unread || 0) + 1 };
    if (handoff) { upd.ai_paused_until = new Date(Date.now() + 2 * 3600e3).toISOString(); upd.admin_unread = (th.admin_unread || 0) + 1; }
    await sb.from("chat_threads").update(upd).eq("id", thread_id);
    if (handoff && !test) {
      try {
        await sb.rpc("push_send", { p_title: "🙋 손님 채팅 — 직원 확인 필요", p_body: `${th.cust_name || "손님"}: ${(last.body || "").slice(0, 60)}${out.reason ? " · " + out.reason : ""}`, p_tag: "ai-" + thread_id, p_kind: "msg" });
      } catch (_) { /* 푸시 실패해도 답장은 유지 */ }
    }
    await log({ thread_id, msg_id, action: handoff ? "handoff" : "replied", reason: out.reason || null, model: MODEL, in_tokens: usage.input_tokens, out_tokens: usage.output_tokens });
    return json({ ok: true, handoff, reply, reply_en: out.reply_en || null, reason: out.reason || null, eta: eta?.mode || null });
  } catch (e) {
    await log({ thread_id, msg_id, action: "error", reason: String(e).slice(0, 500), model: MODEL });
    return json({ error: String(e) }, 500);
  }
});
