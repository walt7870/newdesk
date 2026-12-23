// NewDesk 图标生成脚本。
//
// 用法（在仓库根目录）：
//   node design/gen-icons.mjs
//
// 依赖：Playwright（node 模块）+ 已下载的 Chromium headless shell，macOS 自带 iconutil。
// 路径可用环境变量覆盖：
//   PLAYWRIGHT_MODULE  playwright 的 index.mjs 绝对路径
//   CHROMIUM_PATH      chromium / chrome-headless-shell 可执行文件
//
// 图形：蓝底 #0a6cff 圆角方形，白色线条两块屏幕错位叠放，前面那块屏幕右下有小圆点。
// 所有输出都由下面的 glyph()/tile() 参数化生成；小尺寸按像素单独加粗线条，
// 透明底的单色图（Android 前景/通知图标、macOS 托盘模板图）用 mask 真正镂空。
// 本脚本同时写出 res/newdesk-icon.svg（主图）和 flutter/assets/icon.svg。

import fs from 'node:fs';
import path from 'node:path';
import os from 'node:os';
import { execFileSync } from 'node:child_process';
import { fileURLToPath, pathToFileURL } from 'node:url';

const ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const PLAYWRIGHT_MODULE =
  process.env.PLAYWRIGHT_MODULE ||
  '/Users/waltniu/project/evalhub/tools/case-browser/node_modules/playwright/index.mjs';
const CHROMIUM_PATH =
  process.env.CHROMIUM_PATH ||
  path.join(
    os.homedir(),
    'Library/Caches/ms-playwright/chromium_headless_shell-1243/chrome-headless-shell-mac-arm64/chrome-headless-shell',
  );

const BLUE = '#0a6cff';
const WHITE = '#ffffff';

// ---- 图形定义（单位：瓷砖坐标，瓷砖 = 0..1024） ----
const BACK = { x: 196, y: 250, w: 500, h: 350, r: 56 };
const FRONT = { x: 388, y: 430, w: 440, h: 330, r: 52 };

/** 根据瓷砖在输出图里的像素边长，决定线宽、间隙和圆点半径（小尺寸加粗）。 */
function metrics(tilePx, o = {}) {
  const upp = 1024 / tilePx; // 每像素多少瓷砖单位
  const sw = o.sw ?? Math.max(60, 1.6 * upp);
  const gap = o.gap ?? (tilePx >= 48 ? 24 : tilePx >= 24 ? Math.min(24, 0.6 * upp) : 0);
  const dot = o.dot ?? Math.max(34, 1.1 * upp);
  return { sw, gap, dot };
}

function rect(R, attrs) {
  return `<rect x="${R.x}" y="${R.y}" width="${R.w}" height="${R.h}" rx="${R.r}" ${attrs}/>`;
}

function dotPos(m) {
  const pad = 34;
  return {
    cx: FRONT.x + FRONT.w - m.sw / 2 - pad - m.dot,
    cy: FRONT.y + FRONT.h - m.sw / 2 - pad - m.dot,
  };
}

let maskSeq = 0;
/**
 * 两块屏幕的图形。bg 不为空时是彩色版（前屏用底色填充遮住后屏）；
 * bg 为空时是透明底单色版（用 mask 把后屏被遮住的部分镂空）。
 */
function glyph(m, { fg = WHITE, bg = null } = {}) {
  const { cx, cy } = dotPos(m);
  const dot = `<circle cx="${cx}" cy="${cy}" r="${m.dot}" fill="${fg}"/>`;
  const frontLine = rect(FRONT, `fill="none" stroke="${fg}" stroke-width="${m.sw}"`);
  if (bg) {
    return [
      rect(BACK, `fill="none" stroke="${fg}" stroke-width="${m.sw}"`),
      m.gap > 0 ? rect(FRONT, `fill="${bg}" stroke="${bg}" stroke-width="${m.sw + 2 * m.gap}"`) : '',
      rect(FRONT, `fill="${bg}" stroke="${fg}" stroke-width="${m.sw}"`),
      dot,
    ].join('');
  }
  const id = `cut${maskSeq++}`;
  return [
    `<mask id="${id}" maskUnits="userSpaceOnUse" x="-512" y="-512" width="2048" height="2048">`,
    `<rect x="-512" y="-512" width="2048" height="2048" fill="#fff"/>`,
    rect(FRONT, `fill="#000" stroke="#000" stroke-width="${m.sw + 2 * m.gap}"`),
    `</mask>`,
    rect(BACK, `fill="none" stroke="${fg}" stroke-width="${m.sw}" mask="url(#${id})"`),
    frontLine,
    dot,
  ].join('');
}

/** 把瓷砖坐标的内容放到画布 (x, y, size) 处。 */
function place(x, y, size, inner) {
  return `<g transform="translate(${x} ${y}) scale(${size / 1024})">${inner}</g>`;
}

function svgDoc(inner, defs = '') {
  return `<svg xmlns="http://www.w3.org/2000/svg" width="1024" height="1024" viewBox="0 0 1024 1024">${defs}${inner}</svg>`;
}

/**
 * 小尺寸（瓷砖 < 40px）专用：直接在输出像素坐标里画，边缘对齐像素网格，线宽取整数像素。
 * (tx, ty, ts) 是瓷砖在输出图里的位置和边长（像素）。
 */
function snappedGlyph(tx, ty, ts, { fg = WHITE, bg = null } = {}) {
  const k = ts / 1024;
  const sw = Math.max(1, Math.round(60 * k * 1.25));
  const gap = 1;
  const box = (R) => ({
    L: Math.round(tx + (R.x - 30) * k),
    T: Math.round(ty + (R.y - 30) * k),
    R: Math.round(tx + (R.x + R.w + 30) * k),
    B: Math.round(ty + (R.y + R.h + 30) * k),
  });
  const line = (b, attrs) => {
    const rx = Math.max(sw * 0.75, 56 * k);
    return `<rect x="${b.L + sw / 2}" y="${b.T + sw / 2}" width="${b.R - b.L - sw}" height="${b.B - b.T - sw}" rx="${rx}" ${attrs}/>`;
  };
  const back = box(BACK);
  const front = box(FRONT);
  const halo = `<rect x="${front.L - gap}" y="${front.T - gap}" width="${front.R - front.L + 2 * gap}" height="${front.B - front.T + 2 * gap}" rx="${Math.max(sw, 56 * k) + gap}"`;
  let dot = '';
  if (ts >= 20) {
    const d = Math.max(1, Math.round(sw * 1.25));
    const x = front.R - sw - 1 - d;
    const y = front.B - sw - 1 - d;
    dot = `<rect x="${x}" y="${y}" width="${d}" height="${d}" rx="${d >= 3 ? d / 2 : 0}" fill="${fg}"/>`;
  }
  if (bg) {
    return [
      line(back, `fill="none" stroke="${fg}" stroke-width="${sw}"`),
      `${halo} fill="${bg}"/>`,
      line(front, `fill="${bg}" stroke="${fg}" stroke-width="${sw}"`),
      dot,
    ].join('');
  }
  const id = `cut${maskSeq++}`;
  return [
    `<mask id="${id}" maskUnits="userSpaceOnUse" x="-4096" y="-4096" width="8192" height="8192">`,
    `<rect x="-4096" y="-4096" width="8192" height="8192" fill="#fff"/>${halo} fill="#000"/></mask>`,
    line(back, `fill="none" stroke="${fg}" stroke-width="${sw}" mask="url(#${id})"`),
    line(front, `fill="none" stroke="${fg}" stroke-width="${sw}"`),
    dot,
  ].join('');
}

/** 以输出像素为坐标的 SVG 文档（小尺寸用）。 */
function pxDoc(px, inner, defs = '') {
  return `<svg xmlns="http://www.w3.org/2000/svg" width="1024" height="1024" viewBox="0 0 ${px} ${px}">${defs}${inner}</svg>`;
}

// ---- 各类图标（画布坐标 0..1024，outPx 为最终像素尺寸） ----

/** 通用彩色图标：圆角方形瓷砖，inset 为四周留白（画布单位）。 */
function tileIcon(outPx, { inset = 0, radiusRatio = 0.2237, shadow = false, circle = false, glyphScale = 1 } = {}) {
  const s = 1024 - 2 * inset;
  const tilePx = (s / 1024) * outPx;
  if (tilePx < 40 && !circle && !shadow) {
    const t = (inset / 1024) * outPx;
    const ts = outPx - 2 * t;
    const shape = `<rect x="${t}" y="${t}" width="${ts}" height="${ts}" rx="${ts * radiusRatio}" fill="${BLUE}"/>`;
    return pxDoc(outPx, shape + snappedGlyph(t, t, ts, { bg: BLUE }));
  }
  const m = metrics(tilePx * glyphScale);
  let defs = '';
  let shape;
  if (circle) {
    shape = `<circle cx="512" cy="512" r="${s / 2}" fill="${BLUE}"/>`;
  } else {
    const r = s * radiusRatio;
    const filter = shadow ? ' filter="url(#shadow)"' : '';
    if (shadow) {
      defs = `<defs><filter id="shadow" x="-20%" y="-20%" width="140%" height="140%"><feDropShadow dx="0" dy="10" stdDeviation="12" flood-color="#000" flood-opacity="0.28"/></filter></defs>`;
    }
    shape = `<rect x="${inset}" y="${inset}" width="${s}" height="${s}" rx="${r}" fill="${BLUE}"${filter}/>`;
  }
  const gs = s * glyphScale;
  const off = (1024 - gs) / 2;
  return svgDoc(shape + place(off, off, gs, glyph(m, { bg: BLUE })), defs);
}

/** 透明底单色图形，fill 为画布宽度占比。 */
function glyphOnly(outPx, { fg = WHITE, fill = 0.92, sw } = {}) {
  // 先用基础线宽估计包围盒，再按像素决定实际线宽。
  const bboxW = BACK.w + (FRONT.x + FRONT.w - BACK.x - BACK.w); // 不含线宽
  const guessSw = 60;
  const s = ((fill * 1024) / (bboxW + guessSw)) * 1024; // 瓷砖在画布上的边长
  const tilePx = (s / 1024) * outPx;
  const m = metrics(tilePx, sw ? { sw } : {});
  const gx0 = BACK.x - m.sw / 2;
  const gx1 = FRONT.x + FRONT.w + m.sw / 2;
  const gy0 = BACK.y - m.sw / 2;
  const gy1 = FRONT.y + FRONT.h + m.sw / 2;
  const scale = (fill * 1024) / (gx1 - gx0);
  const size = 1024 * scale;
  const x = 512 - ((gx0 + gx1) / 2) * scale;
  const y = 512 - ((gy0 + gy1) / 2) * scale;
  if ((size / 1024) * outPx < 40) {
    const k = outPx / 1024;
    return pxDoc(outPx, snappedGlyph(x * k, y * k, size * k, { fg }));
  }
  return svgDoc(place(x, y, size, glyph(m, { fg })));
}

/** macOS App 图标：1024 画布中主体 824，四周 100 留白，带轻微阴影。 */
const macIcon = (px) => tileIcon(px, { inset: 100, radiusRatio: 185.4 / 824, shadow: px >= 64 });
/** 通用（Linux、Flutter 资源、cargo bundle 等）：几乎满幅的圆角方形。 */
const appIcon = (px) => tileIcon(px, { inset: 32, radiusRatio: 0.2237 });
/** Android 旧式方形启动图标。 */
const androidSquare = (px) => tileIcon(px, { inset: 1024 / 24, radiusRatio: 0.2 });
/** Android 圆形启动图标。 */
const androidRound = (px) => tileIcon(px, { inset: 1024 / 24, circle: true, glyphScale: 0.86 });
/**
 * Android 自适应图标前景（108dp 画布，安全区 66dp）。monochrome 层复用它，所以是透明底白色。
 * 让图形最宽处约 50dp。
 */
const androidForeground = (px) => glyphOnly(px, { fill: 50 / 108 });
/** Android 通知小图标：透明底白色。 */
const androidStat = (px) => glyphOnly(px, { fill: 0.92 });
/** macOS 菜单栏模板图：透明底黑色，系统按 alpha 着色。 */
const trayTemplate = (px) => glyphOnly(px, { fg: '#000000', fill: 0.86 });

// ---- 渲染 ----

function pngSize(file) {
  const b = fs.readFileSync(file);
  return [b.readUInt32BE(16), b.readUInt32BE(20)];
}

function buildIco(pngs) {
  const header = Buffer.alloc(6 + 16 * pngs.length);
  header.writeUInt16LE(0, 0);
  header.writeUInt16LE(1, 2);
  header.writeUInt16LE(pngs.length, 4);
  let offset = header.length;
  pngs.forEach(({ size, data }, i) => {
    const e = 6 + 16 * i;
    header.writeUInt8(size >= 256 ? 0 : size, e);
    header.writeUInt8(size >= 256 ? 0 : size, e + 1);
    header.writeUInt8(0, e + 2);
    header.writeUInt8(0, e + 3);
    header.writeUInt16LE(1, e + 4);
    header.writeUInt16LE(32, e + 6);
    header.writeUInt32LE(data.length, e + 8);
    header.writeUInt32LE(offset, e + 12);
    offset += data.length;
  });
  return Buffer.concat([header, ...pngs.map((p) => p.data)]);
}

const { chromium } = await import(pathToFileURL(PLAYWRIGHT_MODULE).href);
const browser = await chromium.launch({ executablePath: CHROMIUM_PATH });
const page = await browser.newPage({ deviceScaleFactor: 1 });

async function render(svg, px) {
  await page.setViewportSize({ width: px, height: px });
  const sized = svg.replace('width="1024" height="1024"', `width="${px}" height="${px}"`);
  await page.setContent(
    `<!doctype html><html><head><style>html,body{margin:0;padding:0;background:transparent}svg{display:block}</style></head><body>${sized}</body></html>`,
  );
  return page.screenshot({ omitBackground: true, clip: { x: 0, y: 0, width: px, height: px } });
}

async function write(rel, svgFn, px) {
  const file = path.join(ROOT, rel);
  fs.mkdirSync(path.dirname(file), { recursive: true });
  fs.writeFileSync(file, await render(svgFn(px), px));
  console.log(`${rel} ${px}x${px}`);
}

/** 按现有文件的尺寸覆盖。 */
async function overwrite(rel, svgFn) {
  const [w] = pngSize(path.join(ROOT, rel));
  await write(rel, svgFn, w);
}

// 1. 主图与矢量资源（不含 filter/style，flutter_svg 可渲染）
const master = appIcon(1024).replace(
  '<svg ',
  '<svg role="img" aria-label="NewDesk" ',
);
fs.writeFileSync(path.join(ROOT, 'res/newdesk-icon.svg'), master + '\n');
fs.writeFileSync(path.join(ROOT, 'res/scalable.svg'), master + '\n');
fs.writeFileSync(path.join(ROOT, 'flutter/assets/icon.svg'), master + '\n');
console.log('res/newdesk-icon.svg res/scalable.svg flutter/assets/icon.svg');

// 2. macOS App 图标：Runner/AppIcon.icns（完整 iconset）
{
  const iconset = fs.mkdtempSync(path.join(os.tmpdir(), 'newdesk-')) + '/AppIcon.iconset';
  fs.mkdirSync(iconset);
  for (const base of [16, 32, 128, 256, 512]) {
    for (const scale of [1, 2]) {
      const px = base * scale;
      const name = `icon_${base}x${base}${scale === 2 ? '@2x' : ''}.png`;
      fs.writeFileSync(path.join(iconset, name), await render(macIcon(px), px));
    }
  }
  execFileSync('iconutil', ['-c', 'icns', '-o', path.join(ROOT, 'flutter/macos/Runner/AppIcon.icns'), iconset]);
  fs.rmSync(path.dirname(iconset), { recursive: true, force: true });
  console.log('flutter/macos/Runner/AppIcon.icns (16..1024)');
}
await write('res/mac-icon.png', macIcon, 1024);

// 3. macOS 菜单栏模板图（tray.rs 用 dark-x2 作为 template）
await overwrite('res/mac-tray-dark-x2.png', trayTemplate);
await overwrite('res/mac-tray-light-x2.png', trayTemplate);

// 4. 通用 PNG（Linux 包、cargo bundle、flutter_launcher_icons 源图）
await write('res/icon.png', appIcon, 1024);
for (const [rel, px] of [
  ['res/32x32.png', 32],
  ['res/64x64.png', 64],
  ['res/128x128.png', 128],
  ['res/128x128@2x.png', 256],
]) {
  await write(rel, appIcon, px);
}

// 5. Windows ICO（不是本次重点，保持一致即可）
{
  const sizes = [16, 20, 24, 32, 40, 48, 64, 128, 256];
  const pngs = [];
  for (const size of sizes) pngs.push({ size, data: await render(appIcon(size), size) });
  fs.writeFileSync(path.join(ROOT, 'res/icon.ico'), buildIco(pngs));
  fs.writeFileSync(path.join(ROOT, 'flutter/windows/runner/resources/app_icon.ico'), buildIco(pngs));
  fs.writeFileSync(path.join(ROOT, 'res/tray-icon.ico'), buildIco([{ size: 32, data: await render(appIcon(32), 32) }]));
  console.log('res/icon.ico flutter/windows/runner/resources/app_icon.ico res/tray-icon.ico');
}

// 6. Android
const RES = 'flutter/android/app/src/main/res';
for (const dpi of ['mdpi', 'hdpi', 'xhdpi', 'xxhdpi', 'xxxhdpi']) {
  await overwrite(`${RES}/mipmap-${dpi}/ic_launcher.png`, androidSquare);
  await overwrite(`${RES}/mipmap-${dpi}/ic_launcher_round.png`, androidRound);
  await overwrite(`${RES}/mipmap-${dpi}/ic_launcher_foreground.png`, androidForeground);
  await overwrite(`${RES}/mipmap-${dpi}/ic_stat_logo.png`, androidStat);
}

// 7. 预览图（只用于人工检查，不进仓库）
if (process.env.PREVIEW_DIR) {
  const dir = process.env.PREVIEW_DIR;
  fs.mkdirSync(dir, { recursive: true });
  for (const px of [16, 32, 64, 1024]) {
    fs.writeFileSync(path.join(dir, `mac-${px}.png`), await render(macIcon(px), px));
  }
  fs.writeFileSync(path.join(dir, 'fg-432.png'), await render(androidForeground(432), 432));
  console.log(`previews -> ${dir}`);
}

await browser.close();
