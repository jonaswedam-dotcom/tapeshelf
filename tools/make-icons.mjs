// Draws the Tapeshelf app icon (orange cassette on a dark ground) as PNGs, with no dependencies.
// Usage: node tools/make-icons.mjs  -> writes icons into ../docs/icons/
import { deflateSync } from "node:zlib";
import { mkdirSync, writeFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

const OUT = join(dirname(fileURLToPath(import.meta.url)), "..", "docs", "icons");
mkdirSync(OUT, { recursive: true });

const hex = h => [1, 3, 5].map(i => parseInt(h.slice(i, i + 2), 16));
const BG_TOP = hex("#221c2a"), BG_BOT = hex("#100e14"), ORANGE = hex("#ff9b3d"), HUB = hex("#ffb066");

// Signed-distance helpers in unit space (0..1)
const sdRoundRect = (x, y, cx, cy, hw, hh, r) => {
  const qx = Math.abs(x - cx) - hw + r, qy = Math.abs(y - cy) - hh + r;
  return Math.hypot(Math.max(qx, 0), Math.max(qy, 0)) + Math.min(Math.max(qx, qy), 0) - r;
};
const sdCircle = (x, y, cx, cy, r) => Math.hypot(x - cx, y - cy) - r;

// Cassette geometry: kept inside the 80% maskable safe circle
const CX = 0.5, CY = 0.5, HW = 0.3, HH = 0.205, R = 0.06;
const REEL_Y = 0.475, REEL_DX = 0.13, REEL_R = 0.072, HUB_R = 0.022;

function shade(x, y) {
  const bg = BG_TOP.map((c, i) => c + (BG_BOT[i] - c) * y);
  // soft orange glow behind the cassette
  const glow = Math.max(0, 1 - Math.hypot(x - 0.5, y - 0.48) / 0.55) ** 2 * 0.22;
  let col = bg.map((c, i) => c + (ORANGE[i] - c) * glow);
  if (sdRoundRect(x, y, CX, CY, HW, HH, R) < 0) col = ORANGE;
  // window strip between the reels
  if (sdRoundRect(x, y, CX, REEL_Y, REEL_DX, REEL_R * 0.55, 0.02) < 0) col = BG_BOT.map((c, i) => c + (ORANGE[i] - c) * 0.18);
  for (const dx of [-REEL_DX, REEL_DX]) {
    if (sdCircle(x, y, CX + dx, REEL_Y, REEL_R) < 0) col = BG_BOT;
    if (sdCircle(x, y, CX + dx, REEL_Y, HUB_R) < 0) col = HUB;
  }
  // tape line under the reels
  if (Math.abs(y - (REEL_Y + REEL_R)) < 0.011 && Math.abs(x - CX) < REEL_DX) col = BG_BOT;
  // label notch at the bottom edge
  if (sdRoundRect(x, y, CX, CY + HH - 0.035, 0.16, 0.035, 0.012) < 0) col = BG_BOT.map((c, i) => c + (ORANGE[i] - c) * 0.55);
  return col;
}

function png(size) {
  const SS = 4, raw = Buffer.alloc(size * (size * 3 + 1));
  for (let py = 0; py < size; py++) {
    raw[py * (size * 3 + 1)] = 0;
    for (let px = 0; px < size; px++) {
      const acc = [0, 0, 0];
      for (let sy = 0; sy < SS; sy++) for (let sx = 0; sx < SS; sx++) {
        const c = shade((px + (sx + 0.5) / SS) / size, (py + (sy + 0.5) / SS) / size);
        acc[0] += c[0]; acc[1] += c[1]; acc[2] += c[2];
      }
      const o = py * (size * 3 + 1) + 1 + px * 3;
      for (let i = 0; i < 3; i++) raw[o + i] = Math.round(acc[i] / (SS * SS));
    }
  }
  const crcTable = Array.from({ length: 256 }, (_, n) => { let c = n; for (let k = 0; k < 8; k++) c = c & 1 ? 0xedb88320 ^ (c >>> 1) : c >>> 1; return c >>> 0; });
  const crc = b => { let c = 0xffffffff; for (const x of b) c = crcTable[(c ^ x) & 0xff] ^ (c >>> 8); return (c ^ 0xffffffff) >>> 0; };
  const chunk = (type, data) => { const len = Buffer.alloc(4); len.writeUInt32BE(data.length); const td = Buffer.concat([Buffer.from(type), data]); const c = Buffer.alloc(4); c.writeUInt32BE(crc(td)); return Buffer.concat([len, td, c]); };
  const ihdr = Buffer.alloc(13); ihdr.writeUInt32BE(size, 0); ihdr.writeUInt32BE(size, 4); ihdr[8] = 8; ihdr[9] = 2; ihdr[10] = 0; ihdr[11] = 0; ihdr[12] = 0;
  return Buffer.concat([Buffer.from([137, 80, 78, 71, 13, 10, 26, 10]), chunk("IHDR", ihdr), chunk("IDAT", deflateSync(raw, { level: 9 })), chunk("IEND", Buffer.alloc(0))]);
}

for (const s of [32, 180, 192, 512]) { writeFileSync(join(OUT, `icon-${s}.png`), png(s)); console.log(`icon-${s}.png`); }

// iPhone app icon (Xcode asset catalog)
const IOS = join(dirname(fileURLToPath(import.meta.url)), "..", "ios", "Tapeshelf", "Assets.xcassets", "AppIcon.appiconset");
mkdirSync(IOS, { recursive: true });
writeFileSync(join(IOS, "icon-1024.png"), png(1024));
console.log("ios icon-1024.png");
