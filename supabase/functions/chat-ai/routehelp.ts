// 🗺 "기사님이 다른 데로 가요 / 위치가 이상해요" — 우리 기사가 근처 주문을 묶어 배달 중일 때 정해진 설명 (사장님 12/25)
// - 실제로 그럴 때만 답함: 우리 기사 배달 중 + 같은 기사가 이 손님보다 먼저 들어온 주문을 아직 배달 중
//   아니면 null → 지금까지처럼 AI·직원이 답함 (사실과 다른 설명 방지)
// - 직원이 답한 방에서도 답함 · 같은 설명은 주문당 한 번만 · 주소 변경·정정 요청은 제외 (직원이 봐야 함)
import type { SupabaseClient } from "jsr:@supabase/supabase-js@2";

const AWAY = /다른\s*(곳|데|쪽|방향|목적지|위치|집|동네|건물|길|손님|주문)|(엉뚱|이상)한\s*(곳|데|쪽|방향|위치|길)|딴\s*(곳|데|길)|반대\s*(쪽|편|방향|로)|(위치|지도|목적지|기사|라이더|경로)\S*\s*.{0,12}(이상|틀[리려린]|달라|다르|다른|안\s*맞|멀어)|(wrong|different|other|another|opposite)\s+(way|place|location|destination|direction|area|building|route|side|customer|order)|(rider|driver|map|location|tracker|pin)\b.{0,30}(wrong|different|somewhere else|elsewhere|opposite|away from)|(ibang?|maling?)\s*(lugar|daan|direksyon|lokasyon|location|way)|iba\s+(ang\s+)?(punta|pupuntahan|lokasyon|location)/i;
const CHANGE = /바꿔|바꾸|변경|수정|주소\S*\s*.{0,6}(잘못|틀[리려렸])|(곳|데|쪽|주소|위치)(으?로|에)\s*(와|오|가져|보내|갖다|배달해|배달\s*부탁|부탁|놔|두)|(change|update|correct)\s+(my\s+|the\s+)?(address|location)|(wrong|incorrect)\s+address|(send|deliver|bring|come).{0,20}(to|at)\s+(a\s+)?(another|different|other)/i;
const TOLD = /배달 위치 안내드려요|delivering nearby orders together/;
// "라라무브 예약이 안 잡힌다" 문장은 매년 11/1 ~ 1/1 (마닐라)에만 (사장님 2027-01-02, DB yearend_rider_season 과 같은 기간)
export const riderSeason = (now: number) => { const d = new Date(now + 8 * 3600000).toISOString().slice(5, 10); return d >= "11-01" || d === "01-01"; };

type Msg = { side: string; text: string; tr?: string; img?: boolean };
export const isRouteAsk = (m: Msg) => !m.img && AWAY.test(`${m.text} ${m.tr || ""}`) && !CHANGE.test(`${m.text} ${m.tr || ""}`);

export function routeText(now = Date.now()) {
  const h = riderSeason(now);
  return {
    ko: `배달 위치 안내드려요\n${h ? "현재 라라무브(외부 기사) 예약이 잡히지 않아, " : ""}저희 매장 기사님이 근처 주문을 한 번에 배달하고 있어요. 먼저 들어온 주문부터 배달 중이라 지도에 다른 목적지로 보일 수 있습니다.\n고객님 음식도 기사님이 함께 가지고 출발했으니 조금만 더 기다려 주세요. 늦어져서 정말 죄송합니다 🙏`,
    en: `${h ? "Outside riders (Lalamove) are not available right now, so our" : "Our"} own rider is delivering nearby orders together. Orders that came in first are delivered first, so the map may show a different destination.\nYour food is already with the rider, so please wait just a little longer. We are very sorry for the delay 🙏`,
  };
}

// 마지막 가게 메시지 뒤의 손님 메시지 중 위치 문의 → { ask, others(직원이 봐야 할 다른 말) } · 이미 설명했으면 null
export function routeAsk(msgs: Msg[], isAck: (t: string) => boolean) {
  let i = msgs.length; while (i > 0 && msgs[i - 1].side === "cust") i--;
  const pend = msgs.slice(i), ask = pend.filter(isRouteAsk).pop();
  if (!ask || msgs.some((m) => m.side !== "cust" && TOLD.test(m.text))) return null;
  return { ask, others: pend.filter((m) => !isRouteAsk(m) && (m.img || !isAck(m.text))) };
}

// 같은 기사가 이 손님보다 먼저 들어온 주문을 아직 배달 중인지
export async function earlierStop(sb: SupabaseClient, o: any) {
  if (!o?.rider_id || o.status !== "delivering" || o.arrived_at || o.order_type === "pickup") return false;
  const { count, error } = await sb.from("orders").select("id", { count: "exact", head: true })
    .eq("rider_id", o.rider_id).eq("status", "delivering").is("arrived_at", null).neq("id", o.id).lt("created_at", o.created_at);
  if (error) throw error;
  return (count || 0) > 0;
}
