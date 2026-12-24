// 🔄 빨통 DK 연결 1.5.2 — 배달K "새 버전이 있습니다. 새로고침 하시겠습니까?" 창 자동 확인 (사장님 12/24)
// 이 창은 크롬 기본 확인창이라 떠 있는 동안 배달K 화면이 통째로 멈춤 → 연결 끊김 알림·주문/채팅 멈춤.
// 페이지 안(MAIN world)에서 배달K 코드보다 먼저 실행. 이 문구만 자동 처리하고 다른 확인창은 그대로 띄움.
(() => {
  const RE = /새\s*버전이\s*있습니다[\s\S]*새로고침/, KEY = "ptDkAutoUpdate", WINDOW_MS = 10 * 60000, MAX = 3;
  const native = window.confirm;
  window.confirm = function(msg){
    if(!RE.test(String(msg))) return native.apply(window, arguments);
    if(window.top !== window) return false;   // 답장용 숨은 창은 새로고침하지 않음 (보내는 중 끊김 방지) — 본 화면이 업데이트함
    let log = [];
    try{ log = JSON.parse(sessionStorage.getItem(KEY) || "[]").filter(t => Date.now() - t < WINDOW_MS); }catch(e){}
    if(log.length >= MAX) return false;   // 새로고침이 계속 반복되면 10분 쉼
    try{ sessionStorage.setItem(KEY, JSON.stringify([...log, Date.now()])); }catch(e){}
    return true;
  };
})();
