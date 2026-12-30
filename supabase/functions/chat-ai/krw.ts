// 💱 네이버페이 포인트 결제 원화 금액 — 매장 적용 환율 = 네이버 환율 + 0.5원 (사장님 12/30)
// - 환율은 DB 함수 krw_rate_refresh (sql/krw_rate.sql) 가 매시간 shop_settings.krw_base 에 저장, 여기서는 읽기만 함
// - 3일 넘게 갱신이 안 됐거나 값이 이상하면 금액을 말하지 않고 직원이 안내
// - 금액은 AI 가 계산하지 않고 여기서 계산 · 총 금액 ₱6,000 미만만 가능. 넘으면 포인트 얘기는 빼고 토스페이만 안내 (사장님 12/30)
export const POINTS_LIMIT = 6000;
export function krwRate(st: any): number | null {
  const base = Number(st?.krw_base), add = Number(st?.krw_add ?? 0.5), age = Date.now() - Date.parse(st?.krw_rate_at || "");
  if (!(base > 10 && base < 50) || !(add >= 0 && add < 10) || !(age < 3 * 86400e3)) return null;
  return Math.round((base + add) * 100) / 100;
}
const n = (x: number) => x.toLocaleString("en-US");
const won = (peso: number, rate: number) => Math.round(Math.round(peso * rate * 100) / 100);
// 아직 결제 전인 주문의 총 금액 (끝난·취소·결제된 주문은 제외)
const dueTotal = (o: any) => o?.id && Number(o.total) > 0 && o.paid_total == null && !["done", "cancelled"].includes(o.status) ? Number(o.total) : null;

// 손님 말에 나온 페소 금액: "3500페소", "₱3,500", "1만 2천 페소", "2만페소"
export function pesosIn(t: string): number[] {
  const out: number[] = [], s = String(t || "");
  for (const m of s.matchAll(/(?:(\d+(?:\.\d+)?)\s*만\s*)?(?:(\d+(?:\.\d+)?)\s*천\s*)?([\d,]+)?\s*(?:페소|pesos?|php)/gi)) {
    const v = Number(m[1] || 0) * 10000 + Number(m[2] || 0) * 1000 + Number((m[3] || "0").replace(/,/g, ""));
    if (v > 0) out.push(v);
  }
  for (const m of s.matchAll(/(?:₱|\bphp)\s*(\d[\d,]*)/gi)) out.push(Number(m[1].replace(/,/g, "")));
  return [...new Set(out)].slice(0, 5);
}
// 이 손님이 낼 금액: 결제 전 주문의 총 금액, 없으면 손님이 말한 금액 하나
const amountOf = (own: any, text: string) => dueTotal(own) ?? (pesosIn(text).length === 1 ? pesosIn(text)[0] : null);
// 금액이 한도 이상이면 FAQ 안내에서 포인트 방법을 뺀 설정을 돌려줌 (토스페이만 남김)
export function krwView(st: any, own: any, text = ""): any {
  if ((amountOf(own, text) ?? 0) < POINTS_LIMIT) return st;
  const cut = (t: unknown) => String(t || "").replace(/\n*\[(방법|Option) 2[\s\S]*?(?=\n\n|$)/, "")
    .replace("아래 두 가지 방법 중 하나로 결제해 주세요.", "토스페이(토스 앱)의 GLN으로 QR 결제해 주세요.").replace("Please pay in one of these two ways.", "Please pay by QR with GLN in Toss Pay (the Toss app).")
    .replace("[방법 1 · 토스페이 GLN]", "[토스페이 결제 방법]").replace("[Option 1 · Toss Pay GLN]", "[How to pay with Toss]")
    .replace("(선물 완료 화면)", "").replace(" (or the gift completed screen)", "");
  return { ...st, chat_faq: (st?.chat_faq || []).map((f: any) => /한화|원화/.test(String(f.q || "")) ? { ...f, a: cut(f.a), a_en: cut(f.a_en) } : f) };
}
// 정해진 안내 뒤에 붙는 이 주문의 금액 한 줄 (금액을 모르거나 한도 이상이면 빈 글)
export function pointsLine(st: any, own: any, text = ""): { ko: string; en: string } {
  const rate = krwRate(st), t = amountOf(own, text);
  if (!t || !rate || t >= POINTS_LIMIT) return { ko: "", en: "" };
  return {
    ko: `\n\n💰 포인트로 결제하실 금액: ${n(won(t, rate))}원 (₱${n(t)} × ${rate}원)`,
    en: `\n\n💰 Amount if paying with points: ${n(won(t, rate))} KRW (₱${n(t)} × ${rate})` };
}
// AI 에게 주는 계산 결과 — AI 는 이 숫자만 그대로 씀
export function pointsNote(st: any, own: any, text = ""): string {
  const rate = krwRate(st);
  if (!rate) return "\nPOINTS AMOUNT: exchange rate not available now — staff will tell the KRW amount.";
  const f = (t: number) => t >= POINTS_LIMIT ? `₱${n(t)} → points NOT allowed (₱${n(POINTS_LIMIT)} or more): do not bring up or explain Naver Pay points, guide only to Toss Pay GLN` : `₱${n(t)} → ${n(won(t, rate))}원`;
  const due = dueTotal(own);
  return `\nPOINTS AMOUNT (store rate today: 1 peso = ${rate}원, already calculated, quote exactly): ` +
    [...(due ? [`this order ${f(due)}`] : []), ...pesosIn(text).filter((x) => x !== due).map(f)].join("; ");
}
