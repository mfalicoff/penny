// The household and trip receipt (MAZ-296), shared by its cards: <div class="rcpt" data-receipt="apartment-2026-11" data-part="receipt"></div>.
// data-part is "receipt" (the main receipt), "breakdown" (the optional Subtotals page) or "both".
// The sample: Apartment (Max, Mira, Jo; CAD) in November 2026 and June 2026, and the whole
// Lisbon trip (Max, Sam, Mira, Jo; CAD, paid partly in euros). Printed Sun Nov 29, 2026, 9:41 PM.
// Every amount adds up: lines to the total, shares to the total, payments to the balances.
// Stand-ins for SF Symbols the receipt cards need beyond icons.js (printer, square.and.arrow.up, arrow.down.to.line, tablecells). Load after icons.js.
Object.assign(ICONS, {"print":"<path d=\"M384 368h24a40 40 0 0040-40V168a40 40 0 00-40-40H104a40 40 0 00-40 40v160a40 40 0 0040 40h24\" fill=\"none\" stroke=\"currentColor\" stroke-linecap=\"round\" stroke-linejoin=\"round\" style=\"stroke-width:var(--sw,32px)\"/><rect x=\"128\" y=\"240\" width=\"256\" height=\"208\" rx=\"24\" fill=\"none\" stroke=\"currentColor\" stroke-linejoin=\"round\" style=\"stroke-width:var(--sw,32px)\"/><path d=\"M384 128v-24a40 40 0 00-40-40H168a40 40 0 00-40 40v24\" fill=\"none\" stroke=\"currentColor\" stroke-linecap=\"round\" stroke-linejoin=\"round\" style=\"stroke-width:var(--sw,32px)\"/><circle cx=\"392\" cy=\"184\" r=\"24\" fill=\"currentColor\"/>","share":"<path d=\"M336 192h40a40 40 0 0140 40v192a40 40 0 01-40 40H136a40 40 0 01-40-40V232a40 40 0 0140-40h40M336 128l-80-80-80 80M256 321V48\" fill=\"none\" stroke=\"currentColor\" stroke-linecap=\"round\" stroke-linejoin=\"round\" style=\"stroke-width:var(--sw,32px)\"/>","download":"<path d=\"M256 80v256M160 240l96 96 96-96M96 416h320\" fill=\"none\" stroke=\"currentColor\" stroke-linecap=\"round\" stroke-linejoin=\"round\" style=\"stroke-width:var(--sw,32px)\"/>","grid-sheet":"<rect x=\"64\" y=\"96\" width=\"384\" height=\"320\" rx=\"40\" fill=\"none\" stroke=\"currentColor\" style=\"stroke-width:var(--sw,32px)\"/><path d=\"M64 208h384M64 312h384M192 96v320\" fill=\"none\" stroke=\"currentColor\" stroke-linecap=\"round\" stroke-linejoin=\"round\" style=\"stroke-width:var(--sw,32px)\"/>"});

const RECEIPTS = {
  "apartment-2026-11": {
    name: "Apartment", kind: "Household receipt", period: "November 1–30, 2026", stamp: ["SUN 29 NOV 2026", "9:41 PM"],
    members: "Max · Mira · Jo", currency: "CAD", code: "APT 2026 11",
    lines: [
      ["NOV 01", "Rent", "2,900.00", "Max paid · by rent share"],
      ["NOV 02", "Internet", "65.10", "Mira paid"],
      ["NOV 03", "Costco run", "184.20", "Jo paid"],
      ["NOV 04", "Hydro", "96.30", "Mira paid"],
      ["NOV 06", "Cleaning supplies", "41.70", "Mira paid"],
      ["NOV 08", "Pizza night", "54.60", "Max paid"],
      ["NOV 10", "Amazon.com", "42.00", "US$29.99 · Jo paid"],
      ["NOV 12", "Metro", "132.45", "Max paid"],
      ["NOV 15", "Hardware store", "38.40", "Jo paid"],
      ["NOV 18", "Gas bill", "72.90", "Mira paid"],
      ["NOV 21", "IGA", "118.20", "Jo paid"],
      ["NOV 24", "Plants", "47.70", "Max paid"],
      ["NOV 26", "Housewarming wine", "36.00", "Mira paid"],
      ["NOV 28", "Metro", "96.60", "Max paid"],
    ],
    total: "$3,926.15",
    shares: [["Max", "1,792.05"], ["Mira", "1,067.05"], ["Jo", "1,067.05"]],
    settle: ["Settle up · Nov 30", [["Mira pays Max", "755.05"], ["Jo pays Max", "684.25"]]],
    cats: [["Home", "3,304.10", 84], ["Groceries", "531.45", 14], ["Food & drinks", "90.60", 2]],
    people: [["Max", "3,231.35", "1,792.05", "+1,439.30"], ["Mira", "312.00", "1,067.05", "−755.05"], ["Jo", "382.80", "1,067.05", "−684.25"]],
  },
  "apartment-2026-06": {
    name: "Apartment", kind: "Household receipt", period: "June 1–30, 2026", stamp: ["SUN 29 NOV 2026", "9:41 PM"],
    members: "Max · Mira · Jo", currency: "CAD", code: "APT 2026 06",
    lines: [], total: "$0.00", shares: [], settle: null, cats: [], people: [],
  },
  lisbon: {
    name: "Lisbon", kind: "Trip receipt", period: "Nov 12–19, 2026 · whole trip", stamp: ["SUN 29 NOV 2026", "9:41 PM"],
    members: "Max · Sam · Mira · Jo", currency: "CAD", code: "LIS 2026 11",
    lines: [
      ["OCT 02", "Flights", "824.00", "Sam paid"],
      ["OCT 08", "Apartment in Alfama", "368.00", "Max paid"],
      ["NOV 03", "Travel insurance", "22.40", "Mira paid"],
      ["NOV 13", "Pastéis de Belém", "28.16", "€18.40 · Jo paid"],
      ["NOV 14", "Tram 28 day passes", "42.24", "€27.60 · Mira paid"],
      ["NOV 15", "Dinner in Bairro Alto", "217.28", "€142.00 · Max paid"],
      ["NOV 16", "Sintra train", "29.40", "€19.20 · Sam paid"],
      ["NOV 17", "Fado night", "146.88", "€96.00 · Jo paid"],
      ["NOV 18", "Pingo Doce", "59.32", "€38.77 · Mira paid"],
    ],
    total: "$1,737.68",
    shares: [["Max", "434.42"], ["Sam", "434.42"], ["Mira", "434.42"], ["Jo", "434.42"]],
    settle: ["Settle up · whole trip", [["Mira pays Sam", "310.46"], ["Jo pays Sam", "108.52"], ["Jo pays Max", "150.86"]]],
    cats: [["Transport", "895.64", 52], ["Stay", "368.00", 21], ["Food & drinks", "245.44", 14], ["Fun", "146.88", 8], ["Groceries", "59.32", 3], ["Health", "22.40", 1]],
    people: [["Max", "585.28", "434.42", "+150.86"], ["Sam", "853.40", "434.42", "+418.98"], ["Mira", "123.96", "434.42", "−310.46"], ["Jo", "175.04", "434.42", "−259.38"]],
  },
};

function receiptHead(r, title) {
  return `<div class="logo"><i><i data-i="leaf"></i></i>PENNY</div>
    <div class="name">${r.name}</div>
    <div class="kind">${(title || r.kind).toUpperCase()}</div>
    <div class="period">${r.period.toUpperCase()}</div>
    <hr>
    <div class="kv"><span>${r.stamp[0]}</span><span>${r.stamp[1]}</span></div>
    <div class="kv"><span>${r.members}</span><span>${r.currency}</span></div>
    <hr>`;
}

function receiptFoot(r) {
  return `<div class="thanks">*** THANK YOU FOR ***<br>SPLITTING WITH PENNY</div>
    <div class="barcode"></div>
    <div class="code">${r.code}</div>
    <div class="small" style="margin-top:8px">Penny records who paid.<br>It never moves money.</div>`;
}

function receiptMain(r) {
  const body = r.lines.length
    ? r.lines.map(([d, t, a, s]) => `<div class="ln"><span class="d">${d}</span><span class="t">${t}</span><span class="a">${a}</span></div><div class="sub">${s}</div>`).join("")
    : `<div class="empty"><div class="big">- - -</div><div style="margin-top:10px"><b>NO SHARED EXPENSES</b></div><div class="small">in ${r.period.replace(/ \d+–\d+,/, "")}</div></div>`;
  const shares = r.shares.length
    ? `<hr><div class="hd">EACH MEMBER'S SHARE</div>${r.shares.map(([n, v]) => `<div class="kv in"><span>${n}</span><span>${v}</span></div>`).join("")}`
    : "";
  const settle = r.settle
    ? `<hr><div class="hd">${r.settle[0].toUpperCase()}</div>${r.settle[1].map(([n, v]) => `<div class="kv in"><span>${n}</span><span>${v}</span></div>`).join("")}`
    : `<hr><div class="c">Nothing to settle</div>`;
  return `<div class="paper">${receiptHead(r)}${body}<hr>
    <div class="kv"><span>${r.lines.length} ${r.lines.length === 1 ? "ITEM" : "ITEMS"}</span><span>${r.currency}</span></div>
    <hr class="dbl"><div class="tot"><span>TOTAL</span><span>${r.total}</span></div><hr class="dbl">
    ${shares}${settle}<hr>${receiptFoot(r)}</div>`;
}

function receiptBreakdown(r) {
  const cats = r.cats.map(([n, v, p]) => `<span>${n}</span><span>${v}</span><span class="bar" style="width:${Math.max(p, 2)}%"></span>`).join("");
  const people = r.people.map(([n, paid, share, net]) => `<span class="n">${n}</span><span>${paid}</span><span>${share}</span><span><b>${net}</b></span>`).join("");
  return `<div class="paper torn-top">${receiptHead(r, "Subtotals")}
    <div class="hd">BY CATEGORY</div>
    <div class="bars" style="margin-top:4px">${cats}</div>
    <hr>
    <div class="hd">BY PERSON</div>
    <div class="grid4" style="margin-top:4px"><span class="h"></span><span class="h">PAID</span><span class="h">SHARE</span><span class="h">NET</span>${people}</div>
    <hr>
    <div class="kv"><span>TOTAL</span><b>${r.total}</b></div>
    <div class="small" style="margin-top:10px">Subtotals in ${r.currency}, the ${r.kind.startsWith("Trip") ? "trip's" : "household's"} currency.<br>Net is paid minus share.</div>
  </div>`;
}

document.addEventListener("DOMContentLoaded", () => {
  document.querySelectorAll("[data-receipt]").forEach((el) => {
    const r = RECEIPTS[el.dataset.receipt];
    const part = el.dataset.part || "receipt";
    el.innerHTML = part === "breakdown" ? receiptBreakdown(r)
      : part === "both" ? `${receiptMain(r)}<div style="height:18px"></div>${receiptBreakdown(r)}`
      : receiptMain(r);
    if (typeof drawIcons === "function") drawIcons(el);
  });
});
