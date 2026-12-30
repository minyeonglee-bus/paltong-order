// 📦 직원이 "받으셨을까요?"라고 물은 방에서 손님이 "네 / 받았습니다"라고 하면 정해 둔 문구를 한 번 보냄 (사장님 12/30)
// - dk_received_replies 에 등록된 방만 · 한 번만 · 기한 지나면 안 나감
// - 바로 앞 가게 메시지가 받았는지 묻는 말일 때만, 손님 말이 전부 "받았다"는 뜻일 때만 (못 받음·빠짐·질문이 섞이면 안 나감)
type Msg = { side: string; text: string; tr?: string; img?: boolean };
const ASKED = /받으셨|받았나요|받으신|did you (get|receive)|received\s*(it|your)?.*\?/i;
const YES = "(?:네+|넵+|넹+|넴|녜|예+|응+|ㅇㅇ+|yes+|yep|yup|opo|oo)";
const GOT = "(?:받았(?:습니다|어요|어용|아요|네요|음|슴다|습니당)|수령(?:했습니다|했어요|완료)|잘먹(?:겠습니다|을게요|을께요|고있어요|고있습니다)|(?:i)?(?:got|received)(?:it)?)";
const FILL = "(?:방금|지금|아까|잘|다|음식|배달|도착해서|덕분에|감사(?:합니다|해요|드립니다|드려요)|고맙습니다|고마워요|thankyou|thanks|po|요)";
const FULL = new RegExp(`^(?:${YES}|${GOT}|${FILL})+$`, "i");
const CORE = new RegExp(`^${YES}|${GOT}`, "i");
export function isReceived(t: string) {
  if (/[?？]/.test(t)) return false;
  const x = String(t || "").replace(/[\p{Extended_Pictographic}\uFE0F\u200D]/gu, "").replace(/[ㅎㅋㅠㅜ^~.!,♡♥\s]+/gu, "");
  return FULL.test(x) && CORE.test(x);
}
export function receivedAnswer(msgs: Msg[]) {
  let i = msgs.length; while (i > 0 && msgs[i - 1].side === "cust") i--;
  const pend = msgs.slice(i), asked = msgs[i - 1];
  return !!asked && !asked.img && ASKED.test(asked.text) && pend.length > 0 && pend.every((m) => !m.img && isReceived(m.text));
}
