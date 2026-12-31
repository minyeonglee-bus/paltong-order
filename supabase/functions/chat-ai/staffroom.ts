// ⏱ 직원이 이미 답한 배달K 방이라도, 손님이 시간을 물었는데 직원이 약 30초 안에 답하지 않으면
//    그 질문에만 AI가 정해진 시간 안내를 보냄 (사장님 12/23). 30초 대기는 확장 프로그램(chatbot.js)이 함.
// - 문구는 AI 가 짓지 않고 정해진 것만: 앞 주문 1개 조리중 → 40분 · 2개 → 50분 · 3개 이상 → 1시간 이상 (사장님 12/24·12/29, busyReply) · 내 주문 조리중 → 치킨 35분(다른 음식도 있으면 35분 이상), 그 외 20~30분 (12/29, soloReply) · 배달중 → 기사 GPS
// - 시간 질문이 아니거나 답할 근거가 없으면 null → 지금까지처럼 AI 는 빠짐
const TIME_ASK = /얼마나\s*(더\s*)?(걸|남|기다|오래)|몇\s*분|몇\s*시|언제|오래\s*걸|how\s*(much\s*)?long|how\s*many\s*min|what\s*time|\beta\b|\bwhen\b.*(arriv|com(e|ing)|deliver|ready|here|food|order)|gaano.*(katagal|tagal)|matagal\s*pa|anong\s*oras|kailan/i;
const NOT_ORDER_TIME = /영업|오픈|마감|문\s*(열|닫)|\b(open|close|closing)\b|예약/i;   // 영업시간·예약 문의는 직원에게

type Msg = { side: string; text: string; tr?: string; img?: boolean };
export const isTimeAsk = (m: Msg) => !m.img && TIME_ASK.test(`${m.text} ${m.tr || ""}`) && !NOT_ORDER_TIME.test(`${m.text} ${m.tr || ""}`);

// 마지막 가게 메시지 뒤에 온 손님 메시지들 → 시간 질문 / 그 밖의 말(직원이 봐야 함)
export function pendingAsk(msgs: Msg[], isAck: (t: string) => boolean) {
  let i = msgs.length; while (i > 0 && msgs[i - 1].side === "cust") i--;
  const pend = msgs.slice(i);
  const ask = pend.filter(isTimeAsk).pop() || null;
  const others = pend.filter((m) => !isTimeAsk(m) && (m.img || !isAck(m.text)));
  return { ask, others };
}

// 🍳 앞에서 조리 중인 주문 수 → 안내 문구 (사장님 12/24: 1개 = 40분, 2개 = 50분 · 12/29: 3개 이상 = 1시간 이상, 예상보다 더 걸릴 수 있다고 꼭 알림 · 12/31: 몇 개인지는 말하지 않고 "앞에 진행 중인 주문이 있어요"만). 웹 채팅·배달K 공통
// 치킨이 들어간 주문은 +10분: 1개 = 50분, 2개 = 1시간 (사장님 12/31)
// ahead 가 900 넘으면 주문 폭주 안내: 902 = "2시간 이상" (사장님 12/31 22:13, DB cook_rush · sql/cook_rush.sql)
export function busyReply(ahead: number, own: any = null) {
  const rush = ahead > 900 ? ahead - 900 : 0, long = ahead >= 3, min = 30 + 10 * ahead + (hasChicken(own) ? 10 : 0), hour = min === 60;
  return {
    ko: `현재 앞에 진행 중인 주문이 있어요. 조리에 ${rush ? `${rush}시간 이상` : long ? "1시간 이상" : hour ? "1시간 정도" : `${min}분 정도`} 걸릴 것 같아요. 예상 시간이라 더 걸릴 수 있어요. 배달 시간은 별도이며, 거리와 교통 상황에 따라 달라요. 최대한 빨리 조리해서 보내드릴게요. 기다려 주셔서 감사합니다 🙏`,
    en: `There are orders in progress ahead of yours right now, so cooking should take ${rush ? `${rush} hours or more` : long ? "1 hour or more" : hour ? "about 1 hour" : `about ${min} minutes`}. This is an estimate and it may take longer. Delivery time is separate and depends on distance and traffic. We'll cook and send it out as fast as we can. Thank you for waiting 🙏`,
  };
}

// 🍗 치킨(뼈·순살·후라이드·영계통구이)은 조리 35분 기준 (사장님 12/29: 영계통구이 7:55 주문 → 8:30 완료). DB 함수 has_chicken (sql/cook_start_eta.sql) 과 같은 기준
export const CHICKEN_MIN = 35;
const CHICKEN_IDS = ["chicken_bone", "chicken_boneless", "chicken_boneless_fried", "tonggu"];
const isChicken = (l: any) => CHICKEN_IDS.includes(l?.id)
  || (/치킨|통구이/.test(l?.name || "") && !/치킨\s*무|소스\s*추가|치킨\s*소스/.test(l?.name || ""));
export const hasChicken = (o: any) => (Array.isArray(o?.items) ? o.items : []).some(isChicken);
// 치킨 말고 다른 음식도 있는지 (음료·술·공기밥·소스·치킨무·서비스 제외) → "35분 이상" (사장님 12/29). DB 함수 has_other_food 와 같은 기준
const LIGHT = /콜라|사이다|로얄|쿨피스|생수|맥주|산미구엘|소주|참이슬|처음처럼|진로|막걸리|^새로|복분자|공기밥|소스|치킨\s*무|수저|젓가락|coke|cola|sprite|royal|coolpis|beer|san\s*mig|soju|water|sauce|radish|(plain|steamed)\s*rice/i;
const hasOtherFood = (o: any) => (Array.isArray(o?.items) ? o.items : []).some((l: any) => !isChicken(l) && String(l?.svc || "") !== "true" && !LIGHT.test(l?.name || ""));
// 앞 주문이 없고 본인 주문이 조리 중일 때의 문구. 웹 채팅·배달K 공통
export function soloReply(own: any) {
  const c = hasChicken(own), more = c && hasOtherFood(own);
  return {
    ko: `현재 조리 중입니다. 조리에 ${c ? CHICKEN_MIN : "20~30"}분 ${more ? "이상" : "정도"} 걸릴 것 같아요. 예상 시간이라 더 걸릴 수 있어요. 배달 시간은 별도이며, 거리와 교통 상황에 따라 달라요. 기다려 주셔서 감사합니다 🙏`,
    en: `Your order is being cooked now. Cooking should take ${more ? `${CHICKEN_MIN} minutes or more` : `about ${c ? CHICKEN_MIN : "20–30"} minutes`}. This is an estimate and it may take longer. Delivery time is separate and depends on distance and traffic. Thank you for waiting 🙏`,
  };
}

export function timeReply(own: any, ahead: number, eta: any): { ko: string; en: string; handoff: boolean; why: string } | null {
  if (!own || own.order_type === "pickup" || own.scheduled_at) return null;
  if (eta?.mode === "live") {
    const km = String(eta.text).match(/about ([\d.]+ k?m) \(/), mi = String(eta.text).match(/in about (\d+)–(\d+) minutes/);
    if (!km || !mi) return null;
    return { ko: `기사님이 지금 약 ${km[1].replace(" ", "")} 거리에 계세요. 약 ${mi[1]}~${mi[2]}분 후 도착 예정이에요 🛵 조금만 기다려 주세요!`,
      en: `The rider is about ${km[1]} away and should arrive in around ${mi[1]}–${mi[2]} minutes 🛵 Thank you for waiting!`, handoff: false, why: "기사 GPS 도착 예상" };
  }
  if (eta?.mode === "staff") return { ko: "기사님 위치를 바로 확인해서 알려드릴게요. 직원이 곧 답장드릴게요. 기다려 주셔서 감사합니다 🙏",
    en: "We'll check where the rider is right away — a staff member will reply shortly. Thank you for waiting 🙏", handoff: true, why: `도착 시간 문의 · ${eta.why}` };
  if (eta || own.status !== "confirmed" || own.cooked_at) return null;
  return ahead > 0
    ? { ...busyReply(ahead, own), handoff: false, why: `앞 주문 ${ahead}건 조리중` }
    : { ...soloReply(own), handoff: false, why: "조리중 · 앞 주문 없음" };
}
