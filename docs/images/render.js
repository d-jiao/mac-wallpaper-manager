// Draws the README illustrations. Needs Node with Playwright and Chromium, plus the Inter font and
// a Chinese font (Noto Sans CJK SC or similar):  node docs/images/render.js
const path = require("path");
const { chromium } = require("playwright");

// Wallpapers, drawn on a 320 × 180 canvas.
const windows = (x, y, cols, rows) =>
  Array.from({ length: cols * rows }, (_, i) => i)
    .filter((i) => (i * 7 + x) % 5 < 3)
    .map((i) => `<rect x="${x + (i % cols) * 7}" y="${y + Math.floor(i / cols) * 9}" width="3" height="4" fill="#ffd98a"/>`)
    .join("");
const tower = (x, y, w, color) =>
  `<rect x="${x}" y="${y}" width="${w}" height="${180 - y}" fill="${color}"/>` +
  windows(x + 4, y + 6, Math.floor((w - 4) / 7), Math.floor((172 - y) / 9));
const sky = (id, ...colors) =>
  `<linearGradient id="${id}" x1="0" y1="0" x2="0" y2="1">${colors
    .map((c, i) => `<stop offset="${i / (colors.length - 1)}" stop-color="${c}"/>`)
    .join("")}</linearGradient>`;
const fill = (id) => `<rect width="320" height="180" fill="url(#${id})"/>`;

const scenes = {
  hills: fill("s-hills") +
    `<circle cx="232" cy="62" r="20" fill="#fff4cf"/>
     <path d="M0 112 Q50 72 110 104 T220 96 T320 104 V180 H0Z" fill="#8cc4a0"/>
     <path d="M0 136 Q70 98 150 132 T320 124 V180 H0Z" fill="#4f9d74"/>
     <path d="M0 160 Q90 124 190 154 T320 150 V180 H0Z" fill="#256b4e"/>`,
  lake: fill("s-lake") +
    `<path d="M0 112 L48 58 L82 92 L140 34 L196 96 L238 62 L320 116Z" fill="#6f7fb5"/>
     <path d="M140 34 L122 52 L136 58 L146 50 L158 56Z M48 58 L38 69 L50 72 L59 69Z" fill="#fff"/>
     <rect y="112" width="320" height="68" fill="#4f79ae"/>
     <path d="M0 112 L48 150 L82 126 L140 168 L196 124 L238 146 L320 112Z" fill="#3f6397" opacity=".6"/>
     <path d="M20 128h70M150 140h90M60 156h80M210 164h70" stroke="#c9dcf2" stroke-width="1.5" opacity=".6"/>`,
  tokyo: fill("s-tokyo") +
    `<circle cx="60" cy="40" r="12" fill="#f7e9ff"/>` +
    tower(0, 92, 40, "#2a2459") + tower(44, 66, 34, "#211c4b") + tower(82, 104, 38, "#2f2863") +
    `<path d="M160 30 L163 30 L170 100 L186 180 H137 L153 100Z" fill="#ff6b57"/>
     <rect x="149" y="98" width="25" height="7" fill="#fff"/><rect x="156" y="62" width="11" height="4" fill="#fff"/>` +
    tower(196, 82, 34, "#211c4b") + tower(234, 56, 38, "#2a2459") + tower(276, 96, 44, "#1c1842"),
  harbor: fill("s-harbor") +
    tower(196, 70, 26, "#1a3a57") + tower(226, 48, 30, "#143049") + tower(260, 78, 28, "#1a3a57") + tower(292, 62, 28, "#143049") +
    `<rect y="134" width="320" height="46" fill="#0c2236"/>
     <path d="M204 142v26M240 142v32M274 142v22M306 142v28" stroke="#ffd98a" stroke-width="3" opacity=".45"/>
     <path d="M26 138h84l-12 16H40Z" fill="#e8eef5"/><path d="M66 70v66H30Z" fill="#ff8f70"/><path d="M71 82v54h30Z" fill="#ffd0b8"/>`,
};
const defs = `<svg width="0" height="0" style="position:absolute"><defs>
  ${sky("s-hills", "#6cb7e8", "#cfeaf2", "#ffe9c2")}${sky("s-lake", "#f2a7a0", "#f8d2b8", "#d7dcf0")}
  ${sky("s-tokyo", "#160f3d", "#4a2a7d", "#c4538f")}${sky("s-harbor", "#0a1b33", "#1d4b6b", "#3c8f94")}
</defs></svg>`;
const scene = (name) => `<svg class="scene" viewBox="0 0 320 180">${scenes[name]}</svg>`;

const css = `
  *{box-sizing:border-box;margin:0}
  body{background:transparent;font-family:Inter,"Noto Sans CJK SC","Noto Sans SC","WenQuanYi Zen Hei",sans-serif;color:#1d1d1f;width:960px}
  .card{background:#eef0f6;border-radius:18px;position:relative;overflow:hidden}
  .scene{display:block;width:100%;height:auto}
  .monitor{border:7px solid #1f2026;border-radius:11px;overflow:hidden;background:#1f2026}
  .stand{width:26%;height:18px;margin:0 auto;background:#b9bdc9}
  .foot{width:40%;height:5px;margin:0 auto;border-radius:3px;background:#a5a9b7}`;
const monitor = (name) => `<div class="monitor">${scene(name)}</div><div class="stand"></div><div class="foot"></div>`;

// The menu's text mirrors AppDelegate.rebuild(_:) and addSection(for:to:).
const section = (title, picture, file, minutes) => `
  <div class="head">${title}</div>
  <div class="item preview">${scene(picture)}<span>${file}</span></div>
  <div class="item">Move to Trash</div><div class="item">Show in Finder</div>
  <div class="item off">macOS changes it every ${minutes} minutes</div><hr>`;
const menu = `<style>${css}
  .card{height:712px}
  .screen{position:absolute;left:44px;width:400px}
  .label{margin-top:10px;text-align:center;font-size:15px;font-weight:600;color:#4b4e5c}
  .bar{position:absolute;left:500px;right:0;top:0;height:32px;background:#fbfbfd;display:flex;align-items:center;gap:16px;padding-left:12px;font-size:13.5px;font-weight:500}
  .bar .icon{background:#d5d8e2;border-radius:6px;padding:3px 8px;height:26px}
  .bar .time{margin-left:auto;padding-right:18px}
  .menu{position:absolute;left:512px;top:40px;width:404px;padding:6px;background:#fbfbfd;border-radius:12px;box-shadow:0 0 0 1px #0002,0 14px 36px #1a1f4440;font-size:14px}
  .head{font-size:12px;font-weight:600;color:#7b7d88;padding:5px 12px 3px}
  .item{padding:4px 12px;line-height:18px}.off{color:#a2a4ae}
  .preview{display:flex;align-items:center;gap:10px}.preview .scene{width:240px;border-radius:2px}
  hr{border:0;border-top:1px solid #dcdee6;margin:5px 12px}
  .links{position:absolute;inset:0}
</style>${defs}<div class="card">
  <div class="screen" style="top:42px">${monitor("hills")}<div class="label">Studio Display</div></div>
  <div class="screen" style="top:374px">${monitor("tokyo")}<div class="label">DELL U2723QE</div></div>
  <div class="bar"><span class="icon"><svg width="22" height="20" viewBox="0 0 22 20" fill="none" stroke="#1d1d1f" stroke-width="1.6" stroke-linejoin="round"><path d="M5 5V2.5h15v11h-2.5"/><rect x="2" y="5.5" width="15" height="11.5" rx="1.5"/><path d="M3 15l4-4.5 3 3 2-2 4.5 4"/></svg></span><span class="time">9:41</span></div>
  <div class="menu">
    ${section("Studio Display · Landscapes", "hills", "hills.jpg", 10)}
    ${section("DELL U2723QE · City Nights", "tokyo", "tokyo.jpg", 5)}
    <div class="item">Next Picture on All Screens</div><div class="item">Put Back “bridge.jpg”</div><hr>
    <div class="item">✓ Open at Login</div><div class="item">Quit Wallpaper Manager</div>
  </div>
  <svg class="links" viewBox="0 0 960 712" fill="none" stroke="#5b6cf0" stroke-width="2.5" stroke-linecap="round">
    <path d="M450 150 H506"/><path d="M450 482 C480 482 476 392 506 392"/>
  </svg>
</div>`;

const text = {
  en: {
    trash: "Move to Trash", trashSub: "on the left screen", next: "Next Picture on All Screens", nextSub: "restarts macOS’s wallpaper agent",
    before: "Before", after: "Right after", later: "At that screen’s next change",
    inTrash: "hills.jpg is in the Trash,<br>but still on screen", replaced: "macOS picks a new picture;<br>the other screen isn’t touched", both: "Every screen gets a new picture",
  },
  zh: {
    trash: "Move to Trash（移到废纸篓）", trashSub: "对左边的屏幕操作", next: "Next Picture on All Screens（所有屏幕换下一张）", nextSub: "会重启 macOS 的墙纸进程",
    before: "操作前", after: "刚操作完", later: "该屏幕下次自动更换时",
    inTrash: "hills.jpg 已在废纸篓里，<br>但画面暂时不变", replaced: "macOS 换上新图片，<br>另一块屏幕不受影响", both: "每块屏幕都换上新图片",
  },
};
const pair = (left, right, badge, changed = "") => `<div class="pair">
  <div class="${changed.includes("l") ? "new" : ""}">${monitor(left)}${badge ? `<svg class="badge" viewBox="0 0 32 32"><circle cx="16" cy="16" r="16" fill="#e5484d"/><path d="M9 11h14M13.5 11V8.5h5V11M11 11l1 12.5h8L21 11M14.5 14.5v5.5M17.5 14.5v5.5" stroke="#fff" stroke-width="1.7" fill="none" stroke-linecap="round" stroke-linejoin="round"/></svg>` : ""}</div>
  <div class="${changed.includes("r") ? "new" : ""}">${monitor(right)}</div></div>`;
const step = (title, content, note = "") => `<div class="step"><h3>${title}</h3>${content}<p>${note}</p></div>`;
const arrow = `<svg class="arrow" width="28" height="20" viewBox="0 0 28 20" fill="none" stroke="#7d8192" stroke-width="2.5" stroke-linecap="round" stroke-linejoin="round"><path d="M2 10h23M18 3l7 7-7 7"/></svg>`;
const actions = (t) => `<style>${css}
  .card{padding:26px 28px 14px}
  h2{font-size:19px;font-weight:650}h2 span{font-weight:400;font-size:15px;color:#686b79;margin-left:8px}
  .row{display:flex;align-items:flex-start;margin-top:14px}
  .step{width:276px}h3{font-size:14px;font-weight:600;color:#4b4e5c;text-align:center;margin-bottom:10px}
  p{font-size:14px;line-height:20px;text-align:center;color:#4b4e5c;margin-top:12px;min-height:40px}
  .pair{display:flex;gap:10px}.pair>div{flex:1;position:relative}
  .pair .monitor{border-width:4px;border-radius:7px}.pair .stand{height:9px}.pair .foot{height:4px}
  .new .monitor{box-shadow:0 0 0 3px #5b6cf0}
  .badge{position:absolute;right:-5px;top:-9px;width:32px}
  .arrow{margin:64px 4px 0}
  hr{border:0;border-top:1px solid #d5d8e2;margin:10px 0 22px}
</style>${defs}<div class="card">
  <h2>${t.trash}<span>${t.trashSub}</span></h2>
  <div class="row">${step(t.before, pair("hills", "tokyo"))}${arrow}${step(t.after, pair("hills", "tokyo", true), t.inTrash)}${arrow}${step(t.later, pair("lake", "tokyo", false, "l"), t.replaced)}</div>
  <hr>
  <h2>${t.next}<span>${t.nextSub}</span></h2>
  <div class="row">${step(t.before, pair("hills", "tokyo"))}${arrow}${step(t.after, pair("lake", "harbor", false, "lr"), t.both)}</div>
</div>`;

(async () => {
  const browser = await chromium.launch();
  const page = await browser.newPage({ viewport: { width: 960, height: 800 }, deviceScaleFactor: 2 });
  for (const [name, html] of [["menu", menu], ["actions", actions(text.en)], ["actions.zh-CN", actions(text.zh)]]) {
    await page.setContent(`<!DOCTYPE html><meta charset="utf-8"><body>${html}`);
    await page.locator(".card").screenshot({ path: path.join(__dirname, `${name}.png`), omitBackground: true });
  }
  await browser.close();
})();
