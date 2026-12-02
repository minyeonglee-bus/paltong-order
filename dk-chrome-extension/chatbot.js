// 🤖 빨통 DK 연결 1.5.1 — 배달K 채팅·문의 AI 자동 답장 (사장님 12/2)
// 직원이 보는 배달K 주문 화면은 그대로 두고, 안 보이는 창(iframe)에서:
//   채팅 목록에 새 손님 메시지 → 30초 기다림(직원이 먼저 답하면 넘어감) → 그 방을 목록에서 눌러 열기
//   → 방 제목의 번호·손님 이름이 맞는지 확인 (주소로 바로 열면 다른 손님 방이 열리는 배달K 문제가 있어서)
//   → 마지막 메시지가 손님 글이면 빨통 서버 AI에 물어보고 → 답장 입력 + 전송 → 전송됐는지 확인
// 켜기/끄기: 빨통 관리자 ⚙ 설정 → 채팅 → "배달K에도 AI 자동 답장" (서버가 꺼져 있다고 하면 5분 쉬었다 다시 확인)
(() => {
  if(window.top !== window) return;
  const CYCLE_MS = 15000, WAIT_NEW_MS = 20000;
  const T = el => (el && el.textContent || "").replace(/\s+/g, " ").trim();
  const wait = ms => new Promise(r => setTimeout(r, ms));
  async function waitFor(fn, ms){ const end = Date.now() + ms; while(Date.now() < end){ let v = null; try{ v = fn(); }catch(e){} if(v) return v; await wait(300); } return null; }
  const AUTO_RE = /^(🤖|🔔|📞|📩|📋|🍳|🚚|💁|🛵|🗺️|빨통 배달 위치 확인|Image has been sent)/;   // 우리 AI · 배달K 자동 안내 · 우리 추적 링크

  const rowInfo = r => ({
    ref: T(r.querySelector(".chat-reference")).replace(/\D/g, ""),
    kind: ((r.querySelector(".chat-kind") || {}).dataset || {}).type || "",
    name: T(r.querySelector(".chat-name")),
    time: T(r.querySelector(".chat-time")),
    prev: T(r.querySelector(".chat-message")),
  });
  const CLOSED_RE = /문의를 종료하겠습니다|님이 나갔습니다|종료된 채팅입니다/;
  const sigOf = x => `${x.time}|${x.prev}`;
  const load = async () => (await chrome.storage.local.get("bot")).bot || {};
  const save = bot => chrome.storage.local.set({ bot });

  function chatPage(d){
    const pages = [...d.querySelectorAll(".ion-page")].filter(p => !p.classList.contains("ion-page-hidden") && p.querySelector("app-chat-message-item"));
    return pages[pages.length - 1] || null;
  }
  function readMsgs(page){
    if(!page) return [];
    return [...page.querySelectorAll("app-chat-message-item")].map(it => {
      const ps = [...it.querySelectorAll("p.chat-message-body")].map(T).filter(Boolean);
      const me = !!it.querySelector(".chat-content-bg-me"), other = !!it.querySelector(".chat-content-bg-other");
      const side = me ? "store" : other ? "cust" : (it.querySelector(".ion-text-end") ? "store" : "cust");
      const img = !ps.length && !!it.querySelector(".chat-content-image, img");
      return { side, text: ps[0] || "", tr: ps[1] || "", img };
    }).filter(m => m.text || m.img);
  }

  async function sendText(f, text){
    const d = f.contentDocument, w = f.contentWindow, page = chatPage(d);
    const ta = (page && page.querySelector("ion-textarea.chat-textarea textarea")) || d.querySelector("ion-textarea.chat-textarea textarea");
    if(!ta) return "no_input";
    ta.focus();
    Object.getOwnPropertyDescriptor(w.HTMLTextAreaElement.prototype, "value").set.call(ta, text);
    ta.dispatchEvent(new w.Event("input", { bubbles: true }));
    const ion = ta.closest("ion-textarea"); if(ion) ion.value = text;
    await wait(500);
    const scope = page || d;
    const btn = [...scope.querySelectorAll('ion-icon[name="arrow-up-circle"]'), ...d.querySelectorAll('ion-icon[name="arrow-up-circle"]')]
      .map(i => i.closest("ion-button, button")).find(Boolean);
    if(!btn) return "no_send_button";
    btn.click();
    const head = text.replace(/\s+/g, " ").slice(0, 12);
    const ok = await waitFor(() => { const ms = readMsgs(chatPage(d)); const l = ms[ms.length - 1]; return l && l.side === "store" && l.text.replace(/\s+/g, " ").startsWith(head); }, 12000);
    return ok ? "sent" : "not_confirmed";
  }

  // 안 보이는 창에서 채팅 목록을 눌러 그 방을 엶 → { f, page } 또는 null (주소로 바로 열면 다른 방이 열리는 배달K 문제 때문에 항상 목록 클릭)
  async function openRoom(ref){
    const f = document.createElement("iframe");
    f.style.cssText = "position:fixed;left:-5000px;top:0;width:420px;height:900px;border:0;visibility:hidden";
    f.src = "/order";
    document.body.appendChild(f);
    const d0 = await waitFor(() => { const d = f.contentDocument; return d && d.querySelector("ion-item.chat-row") ? d : null; }, 25000);
    if(!d0) return { f, page: null };
    const seg = [...d0.querySelectorAll("ion-segment-button")].find(b => /^(채팅|chat)/i.test(T(b)));
    if(seg){ seg.click(); await wait(800); }
    const row = [...d0.querySelectorAll("ion-item.chat-row")].find(r => rowInfo(r).ref === ref);
    if(!row) return { f, page: null };
    row.click();
    const re = new RegExp(`/(questions|orders)/${ref}$`);
    const page = await waitFor(() => {
      if(!re.test(f.contentWindow.location.pathname)) return null;
      const p = chatPage(f.contentDocument);
      return p && T(p.querySelector("ion-title")).includes(ref) ? p : null;
    }, 20000);
    if(page) await wait(2000);   // 메시지 다 불러올 때까지
    return { f, page };
  }

  // 📤 웹 자동 안내(접수·조리·기사·배송·도착·필리핀 번호 요청 등)를 배달K 주문 채팅으로 (사장님 12/3)
  async function sendOutbox(){
    const r = await chrome.runtime.sendMessage({ type: "outboxTake" }).catch(() => null);
    const items = (r && r.ok && r.items) || [];
    for(const it of items){
      let ok = false, err = "";
      const { f, page } = await openRoom(String(it.ref));
      try{
        if(!page) err = "no_room";
        else if(/님이 나갔습니다|종료된 채팅입니다/.test(T(page))) { ok = true; err = "closed"; }
        else { const res = await sendText(f, it.body); ok = res === "sent"; err = ok ? "" : res; }
      }catch(e){ err = String(e && e.message || e); }
      finally{ f.remove(); }
      await chrome.runtime.sendMessage({ type: "outboxDone", id: it.id, ok, error: err || null }).catch(() => {});
      const { stat: s0 = {} } = await chrome.storage.local.get("stat");
      await stat({ outLast: Date.now(), outLastRef: it.ref, outLastResult: ok ? (err || "sent") : err, outCount: (s0.outCount || 0) + (ok && !err ? 1 : 0) });
    }
  }

  // 'retry' = 다음 바퀴에 다시 · 'done' = 이 메시지는 끝
  async function handleRoom(x){
    const { f, page } = await openRoom(x.ref);
    try{
      if(!page) return "retry";
      // 🛡 안전장치: 방 제목이 "번호 손님이름" 이어야 보냄 (옆 칸 대화상대는 배달K 닉네임이라 이름이 다를 수 있음)
      const title = T(page.querySelector("ion-title"));
      if(x.name && !title.includes(x.name)){ await stat({ botLastRef: x.ref, botLastResult: "wrong_room" }); return "done"; }
      if(/님이 나갔습니다|종료된 채팅입니다/.test(T(page))) return "done";   // 손님이 나간 문의
      const msgs = readMsgs(chatPage(f.contentDocument)).filter(m => !CLOSED_RE.test(m.text) && !(m.side === "cust" && /^🗺️/.test(m.text)));
      const last = msgs[msgs.length - 1];
      if(!last || last.side !== "cust" || last.img) return "done";
      const r = await chrome.runtime.sendMessage({ type: "aiReply", dk: { ref: x.ref, kind: x.kind, name: x.name, messages: msgs.slice(-16) } }).catch(e => ({ ok: false, error: String(e) }));
      if(r && r.disabled){ disabledUntil = Date.now() + 5 * 60e3; return "retry"; }
      if(!r || !r.ok){ await stat({ botLastRef: x.ref, botLastResult: "error: " + ((r && r.error) || "") }); return "done"; }
      if(!r.reply) return "done";
      const again = readMsgs(chatPage(f.contentDocument)); const l2 = again[again.length - 1];
      if(!l2 || l2.side !== "cust") return "done";   // 그 사이 직원이 답함
      const res = await sendText(f, r.reply);
      const { stat: s0 = {} } = await chrome.storage.local.get("stat");
      await stat({ botLast: Date.now(), botLastRef: x.ref, botLastName: x.name, botLastResult: res + (r.handoff ? " · 직원에게 넘김" : ""), botCount: (s0.botCount || 0) + (res === "sent" ? 1 : 0) });
      return "done";
    }finally{ f.remove(); }
  }
  async function stat(p){ const { stat: s = {} } = await chrome.storage.local.get("stat"); await chrome.storage.local.set({ stat: { ...s, ...p } }); }

  let busy = false, disabledUntil = 0;
  async function cycle(){
    if(!chrome.runtime || !chrome.runtime.id){ clearInterval(timer); return; }   // 확장 프로그램을 새로 고치면 옛 스크립트는 멈춤
    if(busy || !/^\/(order|chats)/.test(location.pathname)) return;   // 주문 화면이나 채팅방을 보고 있어도 동작
    const lease = await chrome.runtime.sendMessage({ type: "botLease" }).catch(() => null);
    if(!lease || !lease.ok) return;   // 배달K 탭이 여러 개면 한 탭만
    busy = true;
    try{
      await sendOutbox();   // 🔔 자동 안내 (+ 서버에 "연결됨" 표시)
      const rows = [...document.querySelectorAll("ion-item.chat-row")].map(rowInfo)
        .filter(x => x.ref && (x.kind === "questions" || x.kind === "orders") && x.name !== "종료된 채팅입니다");
      if(!rows.length) return;
      const bot = await load(); bot.sig = bot.sig || {}; bot.first = bot.first || {}; bot.watch = bot.watch || {};
      if(!bot.init){ for(const x of rows){ bot.sig[x.ref] = sigOf(x); bot.watch[x.ref] = { s: sigOf(x), at: Date.now(), done: true }; } bot.init = Date.now(); await save(bot); return; }   // 처음엔 지금까지 대화는 건너뜀
      // ⏱ 손님 메시지가 2분 넘게 그대로면 직원 폰에 알림 (사장님 12/3)
      if(!bot.watchInit){ for(const x of rows) bot.watch[x.ref] = { s: sigOf(x), at: Date.now(), done: true }; bot.watchInit = Date.now(); }   // 업데이트 전 대화는 알림 안 함
      for(const x of rows.slice(0, 20)){
        const s = sigOf(x), w = bot.watch[x.ref];
        if(AUTO_RE.test(x.prev) || CLOSED_RE.test(x.prev)){ bot.watch[x.ref] = { s, at: Date.now(), done: true }; continue; }
        if(!w || w.s !== s) bot.watch[x.ref] = { s, at: Date.now(), done: false };
      }
      let acted = false;
      if(Date.now() >= disabledUntil) for(const x of rows.slice(0, 20)){
        const s = sigOf(x);
        if(bot.sig[x.ref] === s) continue;
        if(AUTO_RE.test(x.prev) || CLOSED_RE.test(x.prev)){ bot.sig[x.ref] = s; delete bot.first[x.ref]; continue; }
        if(!bot.first[x.ref] || bot.first[x.ref].s !== s){ bot.first[x.ref] = { s, at: Date.now() }; continue; }
        if(Date.now() - bot.first[x.ref].at < WAIT_NEW_MS) continue;
        acted = true;
        const res = await handleRoom(x);
        if(res !== "retry"){ bot.sig[x.ref] = s; delete bot.first[x.ref]; }
        else if((bot.first[x.ref].tries = (bot.first[x.ref].tries || 0) + 1) >= 4){ bot.sig[x.ref] = s; delete bot.first[x.ref]; }
        break;   // 한 바퀴에 한 방만
      }
      if(!acted){
        const due = rows.slice(0, 20).find(x => { const w = bot.watch[x.ref]; return w && !w.done && w.s === sigOf(x) && Date.now() - w.at > 120000; });
        if(due){
          bot.watch[due.ref].done = true;
          const { f, page } = await openRoom(due.ref);
          try{
            const ms = page ? readMsgs(chatPage(f.contentDocument)).filter(m => !CLOSED_RE.test(m.text)) : [];
            const l = ms[ms.length - 1];
            if(page && l && l.side === "cust" && !/님이 나갔습니다|종료된 채팅입니다/.test(T(page))){
              await chrome.runtime.sendMessage({ type: "unanswered", ref: due.ref, name: due.name, text: l.img ? "[사진]" : l.text }).catch(() => {});
              await stat({ waitLast: Date.now(), waitLastRef: due.ref });
            }
          }finally{ f.remove(); }
        }
      }
      for(const k of Object.keys(bot.watch)) if(Date.now() - bot.watch[k].at > 864e5) delete bot.watch[k];
      const keys = Object.keys(bot.sig); if(keys.length > 400) for(const k of keys.slice(0, keys.length - 400)) delete bot.sig[k];
      await save(bot);
    }catch(e){ await stat({ botLastResult: "error: " + String(e && e.message || e) }); }
    finally{ busy = false; }
  }
  const timer = setInterval(cycle, CYCLE_MS);
  setTimeout(cycle, 6000);
})();
