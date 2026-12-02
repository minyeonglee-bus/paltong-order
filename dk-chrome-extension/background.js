// 빨통 DK 연결 — 보내기 담당 (content.js가 읽은 주문을 빨통 주문 앱 dk_inbox 로)
importScripts("config.js");

async function getKey(){
  const { key } = await chrome.storage.local.get("key");
  return (key || PT_DK.DEFAULT_KEY || "").trim();
}
async function rpc(fn, body){
  const r = await fetch(`${PT_DK.SUPABASE_URL}/rest/v1/rpc/${fn}`, {
    method: "POST",
    headers: { "Content-Type": "application/json", apikey: PT_DK.SUPABASE_ANON_KEY, Authorization: `Bearer ${PT_DK.SUPABASE_ANON_KEY}` },
    body: JSON.stringify(body)
  });
  const t = await r.text(); let j = null; try{ j = JSON.parse(t); }catch(e){}
  if(!r.ok) throw new Error((j && (j.message || j.hint)) || t || r.status);
  return j;
}
async function log(patch){
  const { stat = {} } = await chrome.storage.local.get("stat");
  await chrome.storage.local.set({ stat: { ...stat, ...patch } });
}

const bot = { tab: null, at: 0 };
const locks = {};   // 주문번호 → 잠근 시각 (여러 탭이 같은 주문 버튼을 동시에 누르지 않게)
chrome.runtime.onMessage.addListener((msg, sender, reply) => {
  if(msg.type === "lock"){
    const now = Date.now();
    if(locks[msg.dk] && now - locks[msg.dk] < 60000){ reply({ ok: false }); return; }
    locks[msg.dk] = now; reply({ ok: true }); return;
  }
  if(msg.type === "botLease"){   // 🤖 AI 답장은 배달K 탭 하나만 (45초 안에 다른 탭이 잡고 있으면 양보)
    const tab = sender.tab && sender.tab.id, now = Date.now();
    if(bot.tab != null && bot.tab !== tab && now - bot.at < 45000){ reply({ ok: false }); return; }
    bot.tab = tab; bot.at = now; reply({ ok: true }); return;
  }
  (async () => {
    const key = await getKey();
    if(!key) throw new Error("no_key");
    if(msg.type === "order"){
      const j = await rpc("dk_inbox_add", { p_key: key, p_title: msg.title, p_text: msg.text, p_app: "deliveryk-web" });
      const { stat = {} } = await chrome.storage.local.get("stat");
      await log({ lastSent: Date.now(), lastNo: msg.no, count: (stat.count || 0) + (j && j.dup ? 0 : 1), lastError: "" });
      return { ok: true, dup: !!(j && j.dup) };
    }
    if(msg.type === "status"){
      const j = await rpc("dk_status_report", { p_key: key, p_list: msg.list });
      await log({ lastStatus: Date.now(), lastError: "" });
      return { ok: true, todo: (j && j.todo) || [] };
    }
    if(msg.type === "pushResult"){
      await rpc("dk_push_result", { p_key: key, p_dk: msg.dk, p_ok: !!msg.ok, p_level: msg.level == null ? null : msg.level, p_error: msg.error || null });
      const { stat = {} } = await chrome.storage.local.get("stat");
      await log({ lastPush: Date.now(), lastPushNo: msg.dk, lastPushOk: !!msg.ok, lastPushErr: msg.error || "", pushCount: (stat.pushCount || 0) + (msg.ok ? 1 : 0) });
      return { ok: true };
    }
    if(msg.type === "outboxTake"){   // 📤 배달K 채팅으로 보낼 자동 안내 가져오기
      const items = await rpc("dk_outbox_take", { p_key: key });
      return { ok: true, items: items || [] };
    }
    if(msg.type === "unanswered"){   // ⏱ 2분째 답 없음 → 직원 폰 알림
      await rpc("dk_chat_unanswered", { p_key: key, p_ref: msg.ref, p_name: msg.name || null, p_text: msg.text || null });
      return { ok: true };
    }
    if(msg.type === "outboxDone"){
      await rpc("dk_outbox_done", { p_key: key, p_id: msg.id, p_ok: !!msg.ok, p_error: msg.error || null });
      return { ok: true };
    }
    if(msg.type === "aiReply"){   // 🤖 빨통 서버 AI 에게 답장 받기 (보내기는 chatbot.js)
      const r = await fetch(`${PT_DK.SUPABASE_URL}/functions/v1/chat-ai`, {
        method: "POST",
        headers: { "Content-Type": "application/json", apikey: PT_DK.SUPABASE_ANON_KEY, "x-dk-key": key },
        body: JSON.stringify({ dk: msg.dk })
      });
      const j = await r.json().catch(() => ({}));
      if(!r.ok) throw new Error(j.error || ("ai " + r.status));
      await log({ botCheck: Date.now(), botOn: !j.disabled });
      return { ok: true, ...j };
    }
    if(msg.type === "ping"){
      await rpc("dk_inbox_ping", { p_key: key, p_info: msg.info || "" });
      await log({ lastPing: Date.now(), lastError: "" });
      return { ok: true };
    }
    return { ok: false };
  })().then(reply, async e => {
    const m = String(e && e.message || e);
    await log({ lastError: m, lastErrorAt: Date.now() });
    reply({ ok: false, error: m });
  });
  return true;   // 비동기 응답
});
