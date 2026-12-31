// 🤝 조리완료 때 보낸 "직원이 근처 배달과 함께 가져다드려도 괜찮으실까요?"에 손님이 답하면 주문에 표시 (사장님 12/31)
// - 네 → 같이 배송 OK · 아니요/외부로 → 외부배송 원함 · 애매하거나 질문이면 표시하지 않고 지금까지처럼 AI·직원이 답함
// - 묻고 난 뒤 직원이 다른 말을 했으면 "네"가 무엇에 대한 답인지 모르므로 건너뜀
type Msg = { side: string; text: string; img?: boolean; auto?: boolean };
const ASK = /함께 가져다드리려고 하는데 괜찮으실까요/;
const END = "(?=$|[\\s,.!~^ㅎㅋㅠㅜ\\p{Extended_Pictographic}]|괜찮|좋|감사|그렇게|알겠|부탁)";
const YES = new RegExp(`^(?:(?:네+|넵+|넹+|넴|녜|예+|응+|ㅇㅇ+|ㅇㅋ+|오케이|오키|그래요?|콜|ok(?:ay|ie)?|yes+|yep|yup|sure|fine|opo|oo|sige|go ahead|no problem)(?:\\s*po)?${END}|괜찮(?!으시|을까|나요)|좋(?:아|습|네|은)|그렇게\\s*(?:해|하|부탁)|상관\\s*없|문제\\s*없|알겠|알았|가능(?:해|합|하세))`, "iu");
const EXT = /외부|라라무브|그랩|따로|단독|별도|\b(lalamove|grab|separate(ly)?)\b/i;
const NO = /아니[요오야]|아뇨|아녀|^\s*(ㄴㄴ+|노+)\s*[.!~]*$|싫|안\s*(돼|되|괜찮|됩)|\b(no|nope|hindi|ayaw)\b/i;
export type Together = { yes: boolean; more: boolean; text: string };

export function togetherAnswer(msgs: Msg[]): Together | null {
  let i = msgs.length; while (i > 0 && msgs[i - 1].side === "cust") i--;
  const pend = msgs.slice(i);
  let k = -1; msgs.forEach((m, j) => { if (m.side === "store" && ASK.test(m.text)) k = j; });
  if (k < 0 || !pend.length || pend.some((m) => m.img)) return null;
  if (msgs.slice(k + 1).some((m) => m.side === "store" && !m.auto)) return null;
  const t = pend.map((m) => m.text.trim()).join(" ").trim(), body = t.replace(/no (problem|worries)/gi, "ok");
  const yes = YES.test(body), no = NO.test(body), ext = EXT.test(body), q = /[?？]|까요|나요|언제|얼마나/.test(t);
  if (/^\S{1,3}[?？]+$/.test(t)) return null;
  if (ext) return !q && !/말고|않|안\s*해|괜찮|상관|\bnot\b/i.test(body) ? { yes: false, more: false, text: t } : null;
  if (yes && !no) return { yes: true, more: q || t.length > 30, text: t };
  if (no && !yes && !/괜찮/.test(body.replace(/안\s*괜찮/g, "")) ) return { yes: false, more: q || t.length > 30, text: t };
  return null;
}

// 표시하고 직원에게 알림은 DB 함수 together_answer 가 함 (sql/together_ask.sql). moved = 이미 기사 배정·출발한 주문
export function togetherReply(yes: boolean, moved: boolean) {
  if (yes) return { ko: "감사합니다! 저희 직원이 근처 배달과 함께 조심히 가져다드릴게요. 조금만 기다려 주세요 🙏", en: "Thank you po! Our staff will bring your order together with a nearby delivery. Please wait a little 🙏" };
  if (moved) return { ko: "말씀 감사합니다. 직원이 확인하고 바로 답변드릴게요 🙏", en: "Thank you for telling us. Our staff will check and reply right away 🙏" };
  return { ko: "알겠습니다! 외부 배송업체로 알아볼게요. 기사 예약 상황에 따라 더 늦어질 수 있는 점 양해 부탁드려요 🙏", en: "Got it po! We will look for an outside courier. It may take longer depending on rider availability. Thank you for understanding 🙏" };
}
