// 🛵 "얼마나 걸려요?" — 기사앱 GPS 기반 도착 예상 (사장님 12/3)
// - 배송 출발 후 우리 기사 GPS가 5분 안에 들어왔으면: 기사 위치 → 손님 위치 거리로 도착 예상 시간 계산
// - 기사 신호가 없으면(외부 배송·GPS 끊김·손님 위치 없음·조리 끝나고 출발 전): AI가 시간 말하지 않고 직원에게 넘김
// 계산식: 약 5분 + 직선거리 1km당 4분 (11/24~12/3 실제 배달 15건 기준: 1km≈9~12분, 3.4km≈19분, 6km≈27~30분, 14km≈63분)
import type { SupabaseClient } from "jsr:@supabase/supabase-js@2";

export const SIGNAL_MAX_MS = 5 * 60e3;
export const TIME_Q = /얼마나|언제|몇\s*분|몇시|몇 시|오래|아직|도착|오나요|와요\?|오고\s*있|어디(쯤|에)|빨리|how\s*long|when|eta|arriv|where.*(rider|driver|order|food)|still\s*waiting|tagal|kailan|asan|nasaan|dating/i;

const hav = (a: number, b: number, c: number, d: number) => {
  const r = (x: number) => x * Math.PI / 180;
  const h = Math.sin(r(c - a) / 2) ** 2 + Math.cos(r(a)) * Math.cos(r(c)) * Math.sin(r(d - b) / 2) ** 2;
  return 6371 * 2 * Math.asin(Math.sqrt(h));
};
const hm = (t: number) => new Date(t).toLocaleTimeString("en-PH", { timeZone: "Asia/Manila", hour: "numeric", minute: "2-digit" });

export type Eta = { mode: "live" | "staff" | "arrived"; text: string; why?: string } | null;

export async function riderEta(sb: SupabaseClient, o: any): Promise<Eta> {
  if (!o || o.order_type === "pickup" || ["done", "cancelled"].includes(o.status)) return null;
  if (o.arrived_at) return { mode: "arrived", text: "RIDER: the rider has already arrived at the customer." };
  const out = o.status === "delivering" || !!o.picked_up_at;
  if (!out && !o.cooked_at) return null;   // 아직 조리 중 → 기존 '조리 중 주문' 규칙
  const staff = (why: string): Eta => ({ mode: "staff", why,
    text: `RIDER SIGNAL: NOT AVAILABLE (${why}). If the customer asks how long it takes, when it will arrive or where the rider is, do NOT give any time: say kindly that you will check with the rider right away and a staff member will reply shortly, and set handoff=true.` });
  if (!out) return staff("조리 완료 · 기사 출발 전");
  if (!o.rider_id) return staff("외부 배송(라라무브 등) — 기사앱 위치 없음");
  if (o.lat == null || o.lng == null) return staff("손님 위치 좌표 없음");
  const { data: t } = await sb.from("rider_track").select("lat, lng, at").eq("rider_id", o.rider_id)
    .order("at", { ascending: false }).limit(1).maybeSingle();
  if (!t) return staff("기사 GPS 기록 없음");
  const age = Date.now() - new Date(t.at).getTime();
  if (age > SIGNAL_MAX_MS) return staff(`기사 GPS ${Math.round(age / 60e3)}분 전부터 끊김`);
  const km = hav(t.lat, t.lng, o.lat, o.lng);
  const min = Math.max(3, Math.round(5 + 4 * km));
  const lo = min, hi = min + 5;
  return { mode: "live", text: `RIDER LIVE (rider app GPS, ${Math.round(age / 1000)} sec ago): the rider is about ${km < 1 ? Math.round(km * 1000) + " m" : km.toFixed(1) + " km"} (straight line) from the customer → estimated arrival in about ${lo}–${hi} minutes (around ${hm(Date.now() + lo * 60e3)}–${hm(Date.now() + hi * 60e3)} Manila).` };
}

export const ETA_RULE = `
- RIDER ETA (owner rule 12/3, overrides BUSY KITCHEN once the order is out for delivery): if ORDER has "RIDER LIVE" and the customer asks how long / when it arrives / where the rider is, answer from it, e.g. Korean "기사님이 지금 약 2.3km 거리에 계세요. 약 14~19분 후 도착 예정이에요 🛵 조금만 기다려 주세요!" — use the minutes range given, never make it shorter. Do not hand off for this. If ORDER has "RIDER SIGNAL: NOT AVAILABLE", follow that line (no time, handoff=true).`;

// 시간 질문인데 기사 신호가 없으면 AI 답과 상관없이 직원에게 넘김 (시간 지어내기 방지)
export function enforceEta(eta: Eta, custText: string, out: any) {
  if (eta?.mode !== "staff" || !TIME_Q.test(custText)) return out;
  if (out.request === true || out.request === "true") return out;   // 배달K '~주세요' 요청은 그대로 직원에게만
  if (out.handoff === true && !/\d+\s*(분|min)/i.test(String(out.reply_ko || "") + String(out.reply_en || ""))) return out;
  return { ...out, handoff: true, request: false,
    reply_ko: "기사님 위치를 바로 확인해서 알려드릴게요. 직원이 곧 답장드릴게요. 기다려 주셔서 감사합니다 🙏",
    reply_en: "We'll check where the rider is right away — a staff member will reply shortly. Thank you for waiting 🙏",
    reason: `🛵 도착 시간 문의 · ${eta.why}` };
}
