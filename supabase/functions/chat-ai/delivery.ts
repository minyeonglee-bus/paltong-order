// 🛵 "배달 되나요?" → 주소 물어보기 → 주소가 오면 배달비 바로 안내 (배달K 문의방, 사장님 12/30)
// - 금액은 AI 가 정하지 않고 여기서 계산: 카비테·라구나 ₱500 → 가게에서 도로 기준 20km 이상 ₱400 → 나머지는 지역표(shop_settings.delivery_zones)
// - ₱400·₱500 은 주문 금액과 관계없음 (무료배달 없음)
// - 거리 = 직선거리 × 1.3 (주문웹 road_km 함수와 같은 계산). 주소 → 좌표는 DB 함수 geo_search (Photon 무료 지도 검색)
// - 지역도 좌표도 못 찾으면 금액을 말하지 않음 → 자세한 주소를 묻거나 직원에게
export const FAR_KM = 20, FAR_FEE = 400, MAX_KM = 50;   // 50km 넘으면(다른 지방·검색 오류) 직원 확인
type Msg = { side: string; text: string; tr?: string; img?: boolean };
type Hit = { lat: number; lng: number; name: string; addr: string };
export type Quote = { fee: number; freeOver: number | null; area: string; areaEn: string; km: number | null; why: string; check: boolean; ko: string; en: string };

// 손님이 한글로 쓰는 지역 이름 → 지역표 키워드 (먼 곳 먼저)
const ALIAS: [RegExp, string][] = [
  [/카비[테떼태때]|까비떼|바코오르|바쿠르|이무스|다스마리냐스\s*시티|(?<![a-z])cavite(?![a-z]|\s*(st\b|street))/i, "카비테"],
  [/라구나|비[냔난]얀?|칼람바|산타\s*로사|(?<![a-z])laguna(?![a-z]|\s*(st\b|street))/i, "라구나"],
  [/페어\s*뷰/, "fairview"], [/라그로/, "lagro"], [/칼[로루]오[칸깐]|깔로오깐/, "caloocan"], [/발렌수엘라/, "valenzuela"], [/말라본/, "malabon"], [/나보타스/, "navotas"],
  [/마리[키끼]나/, "marikina"], [/안티폴로|안띠뽈로/, "antipolo"], [/카인타/, "cainta"], [/불라[칸깐]/, "bulacan"],
  [/알라[방뱅]/, "alabang"], [/문틴[루룰]파|문띤루빠/, "muntinlupa"], [/라스\s*피[냐나]스|라스삐냐스/, "las pinas"], [/수[캇깟]/, "sucat"], [/메르빌|머빌/, "merville"], [/(?<![a-z])bf(?![a-z])|비에프\s*홈/i, "bf homes"],
  [/보니파시오|비지씨|글로벌\s*시티/, "bgc"], [/[타따][기구귀]이?그/, "taguig"], [/비쿠탄/, "bicutan"], [/맥킨리|멕킨리/, "mckinley"], [/업타운/, "uptown"],
  [/만달[루류]용/, "mandaluyong"], [/[올오]르?티가스/, "ortigas"], [/파[식시]그?(?=\s|$|[,.?!]|시티|에|로|은|도|까지|인데|배달|주소|쪽|지역)/, "pasig"], [/그린힐/, "greenhills"],
  [/[퀘케퀴]손|[퀘케퀴]존/, "quezon city"], [/쿠바오/, "cubao"], [/이스트우드/, "eastwood"], [/산\s*후안/, "san juan"],
  [/뉴포트|뉴폿|리조트\s*월드/, "newport"], [/솔레어/, "solaire"], [/오카다/, "okada"], [/시티\s*오브\s*드림/, "city of dreams"], [/베이\s*쇼어/, "bayshore"],
  [/몰\s*오브\s*아시아|(?<![a-z])moa(?![a-z])/i, "mall of asia"], [/탐보/, "tambo"], [/파라[냐나]케/, "paranaque"],
  [/그린벨트/, "greenbelt"], [/글로리에타/, "glorietta"], [/록웰|락웰/, "rockwell"], [/살세도/, "salcedo village"], [/레가스피/, "legaspi village"],
  [/마카티/, "makati"], [/파[사세]이/, "pasay"], [/말라테/, "malate"], [/에르미타/, "ermita"],
  [/산타\s*아나/, "santa ana"], [/파코/, "paco"], [/삼[팔파]록/, "sampaloc"], [/비논도/, "binondo"], [/톤도/, "tondo"], [/인트라무로스/, "intramuros"], [/퀴아포|키아포/, "quiapo"],
];
const norm = (t: unknown) => " " + String(t || "").normalize("NFD").replace(/[\u0300-\u036f]/g, "").normalize("NFC").toLowerCase().replace(/metro manila/g, " ").replace(/\s+/g, " ") + " ";
// "빨통 말라테점", "말라테에서 출발" 은 가게 이야기라 손님 지역으로 보지 않음
const clean = (t: string) => t.replace(/빨통\s*(말라테\s*(점|지점)?)?|(말라테|malate)\s*에서|pal\s*tong\s*(malate)?/gi, " ").replace(/https?:\/\/\S+/g, " ");
const has = (a: string, k: string) => {
  const w = norm(k).trim(); if (!w) return false;
  if (/[가-힣]/.test(w)) return a.includes(w);
  for (let i = a.indexOf(w); i >= 0; i = a.indexOf(w, i + 1)) if (!/[a-z0-9]/.test(a[i - 1] || " ") && !/[a-z0-9]/.test(a[i + w.length] || " ")) return true;
  return false;
};
// 지역표에서 첫 번째로 맞는 지역 (DB match_zone 과 같은 순서)
export function zoneOf(zones: any[], text: string): any | null {
  return zoneHit(zones, text)?.z || null;
}
// label = 손님이 쓴 한글 지역 이름 (안내 문구에 그대로 씀)
function zoneHit(zones: any[], text: string): { z: any; label: string } | null {
  let t = clean(text);
  for (const [re, k] of ALIAS) if (re.test(t)) t += " , " + k;
  const a = norm(t);
  const z = (zones || []).find((x) => (x.keywords || []).some((k: string) => has(a, k)));
  if (!z) return null;
  const al = ALIAS.find(([re, k]) => re.test(t) && (z.keywords || []).some((x: string) => has(norm(k), x)));
  const m = al ? (t.match(al[0]) || [""])[0].trim() : "";
  const kw = String((z.keywords || []).find((k: string) => has(a, k)) || "");
  const en = /[가-힣]/.test(kw) ? "" : kw.length <= 3 ? kw.toUpperCase() : kw.replace(/(?<![a-z])[a-z]/g, (c) => c.toUpperCase());
  return { z, label: /[가-힣]/.test(m) ? m : en };
}
const isKeyword = (z: any, name: string) => (z?.keywords || []).some((k: string) => norm(k).trim() === norm(name).trim());
const isFixed = (z: any) => Number(z?.fee) >= 500;   // 카비테·라구나: 거리와 상관없이 정해진 금액

const ASK = /배달\s*(비|료|가능|되|돼|안\s*되|해\s*주|하시|하나|지역|범위|오나|올\s*수|갈\s*수)|(까지|으?로|에도?)\s*(배달|오나요|올\s*수)|무료\s*배달|배송\s*(비|료|가능|되|돼)|(?<![a-z])deliver(y|ies|s)?(?![a-z])|nagde-?deliver/i;
export const isDeliveryAsk = (t: string) => ASK.test(t);
const ADDRISH = /(?<![a-z])(st|street|ave|avenue|blvd|boulevard|road|rd|drive|village|subd|subdivision|condo\w*|tower|residences?|hotel|mansion|bldg|building|brgy|barangay|city|mall|plaza|unit|lobby|homes|heights)(?![a-z])|콘도|호텔|타워|빌딩|레지던스|빌리지|스트리트|바랑가이|시티/i;
export const ASKED_ADDR = /주소[^\n]{0,14}(알려|남겨|보내|적어|주시)|(send|share|tell|give|provide)[^\n]{0,30}address|address[^\n]{0,20}(please|po)/i;

const hav = (a: number, b: number, c: number, d: number) => {
  const r = (x: number) => x * Math.PI / 180;
  const h = Math.sin(r(c - a) / 2) ** 2 + Math.cos(r(a)) * Math.cos(r(c)) * Math.sin(r(d - b) / 2) ** 2;
  return 6371 * 2 * Math.asin(Math.sqrt(h));
};
export const roadKm = (st: any, p: { lat: number; lng: number }) => Math.round(hav(Number(st.store_lat), Number(st.store_lng), p.lat, p.lng) * 13) / 10;

// 검색 결과 이름에 있는 낱말이 손님 글에도 있어야 인정 (엉뚱한 곳이 나오는 것 방지)
const WEAK = new Set(["street", "avenue", "road", "drive", "tower", "city", "manila", "metro", "residences", "residence", "condominium", "building", "hotel", "village", "philippines", "barangay", "mall", "plaza", "north", "south", "east", "west", "center", "centre", "the", "district", "homes", "corporate"]);
const words = (t: string) => norm(t).match(/[a-z]{3,}|\d+(?:st|nd|rd|th)/g) || [];
export function sameName(q: string, name: string) {
  const w = new Set(words(q));
  const s = words(name).filter((x) => !WEAK.has(x));
  return s.length > 0 && s.filter((x) => w.has(x)).length >= Math.ceil(s.length / 2);
}
// AI 서버에서는 지도 사이트에 직접 연결이 안 돼서 DB 함수 geo_search (sql/geo_search.sql) 를 거침
async function geo(sb: any, q: string): Promise<Hit | null> {
  try {
    const { data } = await sb.rpc("geo_search", { p_q: q });
    for (const f of Array.isArray(data) ? data : []) {
      const p = f.properties || {}, c = f.geometry?.coordinates || [], name = p.name || p.street || "";
      if (p.countrycode !== "PH" || !sameName(q, name)) continue;
      return { lat: c[1], lng: c[0], name, addr: [p.name, p.street, p.locality, p.district, p.city, p.county, p.state].filter(Boolean).join(", ") };
    }
  } catch (_) { /* 지도 검색이 안 되면 지역표만 사용 */ }
  return null;
}
// 손님 글에서 검색어 만들기: 전체 → 동·호수 뺀 나머지 → 쉼표로 나눈 앞부분
export function queries(text: string): string[] {
  let t = clean(text).replace(/(\+?63|0)9[\d\s.-]{8,}/g, " ");
  for (const [re, k] of ALIAS) t = t.replace(new RegExp(re.source, re.flags.replace("g", "") + "g"), ` ${k === "카비테" ? "cavite" : k === "라구나" ? "laguna" : k} `);
  t = t.replace(/[^\x20-\x7eñÑ]/g, " ").replace(/[?!~()#"]/g, " ").replace(/\s+/g, " ").replace(/(\s*,\s*)+/g, ", ").replace(/^[\s,.]+|[\s,.]+$/g, "");
  if (!/[a-z]{3}/i.test(t)) return [];
  const parts = t.split(", ").map((x) => x.replace(/(?<![a-z])(unit|room|rm|floor|flr|lobby|tower)\s*[\w-]*\d[\w-]*|(?<![a-z0-9])\d+(st|nd|rd|th)?\s*(floor|flr|f)(?![a-z])|(?<![a-z])lobby(?![a-z])|^\d+[a-z]?\s+(?=[a-z])/gi, " ").replace(/\s+/g, " ").trim()).filter((x) => /[a-z]{3}/i.test(x));
  return [...new Set([t, parts.join(", "), ...(parts.length > 1 ? [parts[0] + ", " + parts[parts.length - 1], parts[0]] : [])])].filter(Boolean).slice(0, 4);
}

const p = (n: number) => "₱" + n.toLocaleString("en-US");
export function build(zone: any, place: Hit | null, km: number | null, label = "", given = false): Quote | "far" | null {
  const full = String(zone?.name || ""), nameEn = /^[A-Za-z]/.test(label) ? label : (full.match(/[A-Z].*$/) || [""])[0], nk = full.replace(/\s*[A-Z].*$/, "").trim();
  const nameKo = label || (nk && !/먼 곳|남부/.test(nk) ? nk : nameEn);
  const mk = (fee: number, freeOver: number | null, area: string, areaEn: string, why: string): Quote => {
    const dist = km != null ? ` (매장에서 약 ${km}km)` : "", distEn = km != null ? ` (about ${km} km from our store)` : "";
    const more = km == null && /퀘존/.test(full) && fee < FAR_FEE;   // 퀘존은 넓어서 20km 넘는 곳도 있음
    const ko = fee === 0 ? `네, 배달 가능합니다! ${area}${dist} 배달비는 무료예요 😊`
      : `네, 배달 가능합니다! ${area}${dist} 배달비는 ${p(fee)}입니다.${freeOver ? ` ${p(freeOver)} 이상 주문하시면 배달비가 무료예요 😊` : " 주문 금액과 관계없이 같은 금액이에요 😊"}${more ? ` 매장에서 ${FAR_KM}km 이상이면 ${p(FAR_FEE)}이라, ${given ? "직원이 거리를 확인하고 바로 알려드릴게요." : "정확한 주소를 알려주시면 다시 확인해 드릴게요."}` : ""}`;
    const en = fee === 0 ? `Yes, we deliver! Delivery to ${areaEn}${distEn} is free 😊`
      : `Yes, we deliver! The delivery fee to ${areaEn}${distEn} is ${p(fee)}.${freeOver ? ` It's free for orders of ${p(freeOver)} or more 😊` : " The fee is the same for any order amount 😊"}${more ? ` Places ${FAR_KM} km or more from our store are ${p(FAR_FEE)}, ${given ? "so a staff member will check the distance and reply shortly." : "so please send your exact address and we will check again."}` : ""}`;
    return { fee, freeOver, area, areaEn, km, why, check: more && given, ko, en };
  };
  const spot = place?.name || "";
  if (zone && isFixed(zone)) return mk(Number(zone.fee), null, nk || nameKo, (full.match(/[A-Z].*$/) || [""])[0], nk);
  if (km != null && km > MAX_KM) return "far";
  if (km != null && km >= FAR_KM) return mk(FAR_FEE, null, spot || nameKo || "말씀하신 주소", spot || nameEn || "your address", `${km}km (20km 이상)`);
  if (!zone) return null;
  const fee = Number(zone.fee) || 0, free = fee > 0 && Number(zone.free_over) > 0 ? Number(zone.free_over) : null;
  return mk(fee, free, spot || (nameKo ? nameKo + " 지역" : "말씀하신 지역"), spot || nameEn || "your area", `지역표 ${zone.name}`);
}

export type Ctx = { quote: Quote | null; far: boolean; ask: boolean; looked: boolean; km: number | null };
// 마지막 가게 메시지 뒤 손님 글들로 배달비 계산. 배달·주소 이야기가 아니면 null
export async function deliveryCtx(sb: any, st: any, msgs: Msg[], find = geo): Promise<Ctx | null> {
  let i = msgs.length; while (i > 0 && msgs[i - 1].side === "cust") i--;
  const text = msgs.slice(i).filter((m) => !m.img).map((m) => m.text).join(", ");
  const asked = msgs.slice(Math.max(0, i - 3), i).some((m) => m.side === "store" && ASKED_ADDR.test(m.text));
  let ask = isDeliveryAsk(text);
  const addrish = ADDRISH.test(text), hit = zoneHit(st?.delivery_zones, text), zoneT = hit?.z || null;
  if (zoneT && /배달|배송/.test(text)) ask = true;
  if (!ask && !asked && !(addrish && zoneT)) return null;
  let place: Hit | null = null, km: number | null = null, zone = zoneT;
  if (!(zoneT && isFixed(zoneT)) && (zoneT || addrish || asked)) {
    for (const q of queries(text)) {
      const h = await find(sb, q); if (!h) continue;
      const zh = /cavite/i.test(h.addr.replace(/cavite\s*(st\b|street)/gi, "")) ? (st.delivery_zones || []).find((z: any) => /^카비테/.test(z.name)) : zoneOf(st.delivery_zones, h.addr);
      if (zoneT && zh && zh.name !== zoneT.name) continue;   // 손님이 말한 지역과 다른 곳이 검색됨 → 믿지 않음
      if (zoneT && !zh) continue;
      if (!zoneT && (words(q).length < 2 || words(h.name).some((w) => !WEAK.has(w) && !words(q).includes(w)))) continue;   // 지역 이름이 없으면 건물 이름이 확실히 같을 때만
      zone = zoneT || zh;
      if (!isKeyword(zone, h.name)) { place = h; km = roadKm(st, h); }   // "Quezon City"처럼 지역 이름만 있으면 거리는 말하지 않음
      break;
    }
  }
  const b = build(zone, place, km, hit?.label, asked || addrish);
  return { quote: b && b !== "far" ? b : null, far: b === "far", ask, looked: !!(zoneT || addrish || asked), km };
}
export function feeTable(st: any) {
  return `DELIVERY FEES (DeliveryK, owner 2026-12-30): Cavite and Laguna = ₱500 always. Any address ${FAR_KM} km or more from the store = ₱${FAR_FEE} always, whatever the area. These are the same for any order amount (no free delivery, no minimum order). Otherwise by area: ` +
    (st?.delivery_zones || []).map((z: any) => `${z.name}: ${Number(z.fee) ? "₱" + z.fee : "free"}${Number(z.free_over) > 0 && Number(z.fee) ? ` (free for orders of ₱${z.free_over} or more)` : ""}`).join(" | ") + ". The fee does not depend on the order amount except the free delivery shown. Do not mention any minimum order amount as a condition for delivery. Areas not listed: ask for the exact address.";
}
export function deliveryNote(c: Ctx | null): string {
  if (!c) return "";
  if (c.quote) return `\nDELIVERY QUOTE READY (calculated for what the customer just wrote)\nDELIVERY REPLY (ko): ${c.quote.ko}\nDELIVERY REPLY (en): ${c.quote.en}`;
  if (c.far) return `\nDELIVERY QUOTE: the address looks more than ${MAX_KM} km away. Do NOT tell a fee; say a staff member will check and reply shortly, handoff=true.`;
  return c.looked ? "\nDELIVERY QUOTE: the address could not be found. Do NOT guess a fee or area. If the customer has not given a full address yet, politely ask for the building or street name with the city. If they already gave a full address, say a staff member will check the fee and reply shortly, handoff=true."
    : "\nDELIVERY QUOTE: no address yet. If they ask whether we deliver or how much delivery is, ask them to send their address (building or street name and city) so we can tell the fee right away.";
}
// AI 답에 계산된 금액이 빠졌거나 다른 배달비가 섞이면 계산된 문구로 바꿈
export function enforceQuote(c: Ctx | null, out: any) {
  const q = c?.quote; if (!q) return out;
  if (q.check) out = { ...out, handoff: true, reason: out.reason || "배달 거리 확인 필요 (20km 이상이면 ₱400)" };   // 주소는 받았는데 지도에서 못 찾음
  const nums = (t: unknown) => [...String(t || "").matchAll(/₱\s*([\d,]+)/g)].map((m) => Number(m[1].replace(/,/g, "")));
  const bad = (t: unknown, free: RegExp) => q.fee ? !nums(t).includes(q.fee) : !free.test(String(t || ""));
  if (!bad(out.reply_ko || out.reply, /무료/) && !(out.reply_en && bad(out.reply_en, /free|libre/i)) && out.request !== true && out.silent !== true) return out;
  return { ...out, reply_ko: q.ko, reply_en: q.en, request: false, silent: false };
}
