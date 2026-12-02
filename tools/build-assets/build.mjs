// Builds the TGA textures BIG AUCTION loads in game.
//
//   npm install && npm run build
//
// Sources:
//   * Icons   - Lucide (https://lucide.dev, ISC license), rasterized unmodified
//               from the SVGs shipped in the `lucide-static` npm package.
//   * Shapes  - rounded panels, borders, shadow and the addon logo are drawn
//               here from plain SVG primitives (the logo reuses Lucide's gavel).
//
// The WoW client only reads BLP and TGA, so everything is written as an
// uncompressed 32 bit TGA (bottom-left origin, straight alpha). Monochrome art
// is stored as pure white + alpha so the addon can tint it with
// Texture:SetVertexColor().

import { Resvg } from '@resvg/resvg-js';
import { PNG } from 'pngjs';
import { createRequire } from 'node:module';
import { mkdirSync, readFileSync, writeFileSync, copyFileSync } from 'node:fs';
import { dirname, join, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const require = createRequire(import.meta.url);
const here = dirname(fileURLToPath(import.meta.url));
const media = resolve(here, '../../BigAuction/Media');
const iconDir = join(media, 'Icons');
const texDir = join(media, 'Textures');
mkdirSync(iconDir, { recursive: true });
mkdirSync(texDir, { recursive: true });

const lucideRoot = dirname(require.resolve('lucide-static/package.json'));

// ---------------------------------------------------------------------------
// helpers

/** Rasterize an SVG string to straight-alpha RGBA pixels. */
function rasterize(svg, size) {
  const png = new Resvg(svg, { fitTo: { mode: 'width', value: size } }).render().asPng();
  const img = PNG.sync.read(Buffer.from(png));
  if (img.width !== size || img.height !== size) {
    throw new Error(`unexpected raster size ${img.width}x${img.height}, wanted ${size}`);
  }
  return img; // { width, height, data: RGBA }
}

/** Force every pixel to white, keeping alpha (avoids dark fringes when filtered). */
function whiten(img) {
  const d = img.data;
  for (let i = 0; i < d.length; i += 4) {
    d[i] = 255;
    d[i + 1] = 255;
    d[i + 2] = 255;
  }
  return img;
}

/** Colour art: bleed the colour of opaque pixels into fully transparent ones. */
function bleed(img) {
  const { width: w, height: h, data: d } = img;
  const src = Buffer.from(d);
  for (let y = 0; y < h; y++) {
    for (let x = 0; x < w; x++) {
      const i = (y * w + x) * 4;
      if (src[i + 3] !== 0) continue;
      let r = 0, g = 0, b = 0, n = 0;
      for (let dy = -2; dy <= 2; dy++) {
        for (let dx = -2; dx <= 2; dx++) {
          const xx = x + dx, yy = y + dy;
          if (xx < 0 || yy < 0 || xx >= w || yy >= h) continue;
          const j = (yy * w + xx) * 4;
          if (src[j + 3] === 0) continue;
          r += src[j]; g += src[j + 1]; b += src[j + 2]; n++;
        }
      }
      if (n > 0) {
        d[i] = Math.round(r / n);
        d[i + 1] = Math.round(g / n);
        d[i + 2] = Math.round(b / n);
      }
    }
  }
  return img;
}

/** Encode RGBA pixels as an uncompressed 32 bit true-colour TGA. */
function encodeTga(img) {
  const { width: w, height: h, data } = img;
  const out = Buffer.alloc(18 + w * h * 4);
  out[2] = 2; // uncompressed true colour
  out.writeUInt16LE(w, 12);
  out.writeUInt16LE(h, 14);
  out[16] = 32; // bits per pixel
  out[17] = 0x08; // 8 alpha bits, bottom-left origin
  let o = 18;
  for (let y = h - 1; y >= 0; y--) {
    for (let x = 0; x < w; x++) {
      const i = (y * w + x) * 4;
      out[o++] = data[i + 2]; // B
      out[o++] = data[i + 1]; // G
      out[o++] = data[i]; // R
      out[o++] = data[i + 3]; // A
    }
  }
  return out;
}

function write(dir, name, img) {
  writeFileSync(join(dir, `${name}.tga`), encodeTga(img));
}

const svg = (size, body) =>
  `<svg xmlns="http://www.w3.org/2000/svg" width="${size}" height="${size}" viewBox="0 0 ${size} ${size}">${body}</svg>`;

// ---------------------------------------------------------------------------
// icons (Lucide, white on transparent, 64x64)

const ICONS = [
  'trending-up', 'package', 'repeat', 'book-open', 'receipt-text', 'settings',
  'scan-search', 'radar', 'zap', 'x', 'refresh-cw', 'search', 'coins',
  'shopping-cart', 'store', 'chevron-up', 'chevron-down', 'chevron-right',
  'check', 'info', 'triangle-alert', 'gavel', 'wallet', 'clock', 'trash-2',
  'filter', 'arrow-up-right', 'tag', 'circle-dollar-sign', 'hand-coins',
  'piggy-bank', 'minus', 'plus', 'sparkles', 'layout-dashboard', 'history',
  'circle-help', 'arrow-down', 'arrow-up', 'badge-dollar-sign', 'landmark',
  'box', 'chart-line', 'list-filter', 'loader-circle', 'eye', 'ban',
  'circle-check', 'pin',
  // pages and alerts added with the market, crafting, auctions and farming pages
  'hammer', 'mail', 'bell', 'bell-ring', 'pickaxe', 'star', 'tags', 'trending-down',
  'play', 'pause', 'rotate-ccw', 'timer', 'map-pin', 'inbox', 'flame',
];

const ICON_SIZE = 64;
for (const name of ICONS) {
  const source = readFileSync(join(lucideRoot, 'icons', `${name}.svg`), 'utf8')
    .replace(/currentColor/g, '#ffffff');
  write(iconDir, name, whiten(rasterize(source, ICON_SIZE)));
}
copyFileSync(join(lucideRoot, 'LICENSE'), join(iconDir, 'LICENSE-Lucide.txt'));

// ---------------------------------------------------------------------------
// shapes (drawn at 2x so they stay crisp at any UI scale)
//
// Each rounded shape is a square texture that the addon nine-slices by hand:
// `corner` texture pixels on every side form the corners, the rest stretches.
// Keep these numbers in sync with UI/Theme.lua (T.shapes).

const SHAPES = [
  { radius: 4, size: 32 },
  { radius: 6, size: 32 },
  { radius: 10, size: 64 },
];

for (const { radius, size } of SHAPES) {
  const r = radius * 2;
  write(texDir, `round${radius}`, whiten(rasterize(
    svg(size, `<rect x="0" y="0" width="${size}" height="${size}" rx="${r}" fill="#fff"/>`), size)));
  write(texDir, `border${radius}`, whiten(rasterize(
    svg(size, `<rect x="1" y="1" width="${size - 2}" height="${size - 2}" rx="${r - 1}" fill="none" stroke="#fff" stroke-width="2"/>`), size)));
}

// soft drop shadow: a blurred rounded rect, the frame edge sits 32px (16 UI units) inside
write(texDir, 'shadow', whiten(rasterize(
  svg(128, `<defs><filter id="b" x="-50%" y="-50%" width="200%" height="200%"><feGaussianBlur stdDeviation="11"/></filter></defs>
  <rect x="30" y="34" width="68" height="68" rx="20" fill="#fff" filter="url(#b)"/>`), 128)));

// filled circle (status dots, minimap button)
write(texDir, 'circle', whiten(rasterize(svg(64, `<circle cx="32" cy="32" r="31" fill="#fff"/>`), 64)));

// thin ring (minimap button border)
write(texDir, 'ring', whiten(rasterize(
  svg(64, `<circle cx="32" cy="32" r="29.5" fill="none" stroke="#fff" stroke-width="3"/>`), 64)));

// vertical fade, opaque at the top (header glow / list fades)
write(texDir, 'fade', whiten(rasterize(
  svg(32, `<defs><linearGradient id="g" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#fff" stop-opacity="1"/><stop offset="1" stop-color="#fff" stop-opacity="0"/></linearGradient></defs>
  <rect width="32" height="32" fill="url(#g)"/>`), 32)));

// ---------------------------------------------------------------------------
// logo (full colour): gold tile + Lucide gavel

const gavelPaths = readFileSync(join(lucideRoot, 'icons', 'gavel.svg'), 'utf8')
  .match(/<path[^>]*\/>/g)
  .join('');

const logo = (size, tile) => svg(size, `
  <defs>
    <linearGradient id="g" x1="0" y1="0" x2="0" y2="1">
      <stop offset="0" stop-color="#FFD873"/>
      <stop offset="1" stop-color="#E79A22"/>
    </linearGradient>
  </defs>
  ${tile}
  <g transform="translate(${size * 0.2} ${size * 0.2}) scale(${(size * 0.6) / 24})"
     fill="none" stroke="#231703" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round">
    ${gavelPaths}
  </g>`);

write(texDir, 'logo', bleed(rasterize(
  logo(64, `<rect x="2" y="2" width="60" height="60" rx="15" fill="url(#g)"/>`), 64)));
write(texDir, 'logo-round', bleed(rasterize(
  logo(64, `<circle cx="32" cy="32" r="30" fill="url(#g)"/>`), 64)));

console.log(`icons: ${ICONS.length}, written to ${media}`);
