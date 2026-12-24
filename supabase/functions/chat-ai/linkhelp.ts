// 🔗 배달K 채팅은 라라무브·그랩 말고 다른 링크는 눌리지 않게 막아 둠.
//    우리 기사 위치 링크를 받은 손님이 "링크가 안 눌려요"라고 하면 복사해서 열어 달라고 안내 (사장님 12/24)
// - 직원이 답한 방에서도 답함 (30초 대기는 확장 프로그램이 함) · 방마다 한 번만 · 직원이 이미 복사 안내를 했으면 안 함
const LINK = /링크|\b(link|url)s?\b/i;
const BROKEN = /안\s*(되|돼|됨|됩|눌|열|클릭|터치|들어가)|(눌러|열리|클릭|터치|접속|작동|들어가)\S*\s*(지\s*)?(않|못|안)|못\s*(열|눌|들어)|먹통|(not|n['’]?t|no)\s+(be\s+)?(\w+ing\s+)?(work|open|click|tap|press|access|load)|unable to|broken|unclickable|(ayaw|hindi|di)\s.*(click|open|bukas|pindot|gana)/i;
const ASKS_TO_SEND = /(보내|공유\s*해?)\s*(주|줄)\s*(시면|면|실|세요|수)|(send|share)\s+(me\s+)?(the\s+|a\s+)?(link|url)/i;
const COPY_TOLD = /복사|\bcopy\b/i;
const OUR_LINK = /paltong-order\S*\/track/i;

type Msg = { side: string; text: string; tr?: string; img?: boolean };
export const LINK_KO = "배달K에서 라라무브·그랩 외 다른 링크는 눌리지 않게 막아놔서요 🙏 번거로우시겠지만 링크를 복사해서 인터넷 창(크롬·사파리)에 붙여넣어 확인해 주세요. 감사합니다!";
export const LINK_EN = "Sorry po, the DeliveryK app blocks links other than Lalamove and Grab 🙏 Please copy the link and paste it into your browser (Chrome or Safari) to open it. Thank you!";

export const isLinkTrouble = (m: Msg) => {
  const hit = (t: string) => LINK.test(t) && BROKEN.test(t) && !ASKS_TO_SEND.test(t);
  return !m.img && !ASKS_TO_SEND.test(m.text) && (hit(m.text) || hit(m.tr || ""));
};

// 마지막 가게 메시지 뒤의 손님 메시지 중 링크 문의가 있으면 { ask, others(직원이 봐야 할 다른 말) }
export function linkTrouble(msgs: Msg[], isAck: (t: string) => boolean, trackingUrl = "") {
  let i = msgs.length; while (i > 0 && msgs[i - 1].side === "cust") i--;
  const pend = msgs.slice(i), store = msgs.filter((m) => m.side === "store");
  const ask = pend.filter(isLinkTrouble).pop();
  if (!ask || store.some((m) => COPY_TOLD.test(m.text))) return null;
  if (!OUR_LINK.test(trackingUrl) && !store.some((m) => OUR_LINK.test(m.text))) return null;   // 우리 링크를 받은 주문만
  return { ask, others: pend.filter((m) => !isLinkTrouble(m) && (m.img || !isAck(m.text))) };
}
