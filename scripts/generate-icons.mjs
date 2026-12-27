import { readFile, writeFile } from 'node:fs/promises';
import { chromium } from '@playwright/test';

const directory = new URL('../static/icons/', import.meta.url);
const save = (name, data) => writeFile(new URL(name, directory), data);

// ICO directory entries point at the same PNG data used by modern browsers.
function favicon(images) {
  const header = Buffer.alloc(6 + images.length * 16);
  header.writeUInt16LE(1, 2);
  header.writeUInt16LE(images.length, 4);
  let offset = header.length;
  images.forEach(({ size, png }, index) => {
    const entry = 6 + index * 16;
    header[entry] = header[entry + 1] = size === 256 ? 0 : size;
    header.writeUInt16LE(1, entry + 4);
    header.writeUInt16LE(32, entry + 6);
    header.writeUInt32LE(png.length, entry + 8);
    header.writeUInt32LE(offset, entry + 12);
    offset += png.length;
  });
  return Buffer.concat([header, ...images.map(({ png }) => png)]);
}

const rounded = await readFile(new URL('icon.svg', directory), 'utf8');
const browser = await chromium.launch();
try {
  const page = await browser.newPage({ deviceScaleFactor: 1 });
  const { apple, maskable, pinned } = await page.evaluate((source) => {
    const svg = new DOMParser().parseFromString(source, 'image/svg+xml').documentElement;
    const mark = svg.querySelector('#mark');
    const serialize = () => svg.outerHTML.replace(/\n[ \t]*(?=\n)/g, '') + '\n';

    svg.querySelector('#tile').removeAttribute('rx');
    const apple = serialize();
    // Fit the scoreboard and trophy inside the central 80% diameter safe circle.
    mark.setAttribute('transform', 'translate(64 64) scale(.75) translate(-64 -64)');
    const maskable = serialize();

    mark.removeAttribute('transform');
    mark.setAttribute('color', 'black');
    svg.removeAttribute('width');
    svg.removeAttribute('height');
    svg.querySelectorAll('#tile, #badge-ink, #rows, style, defs').forEach((node) => node.remove());
    svg.querySelector('#frame').setAttribute('fill', 'none');
    return { apple, maskable, pinned: serialize() };
  }, rounded);

  await save('icon-fullbleed.svg', apple);
  await save('icon-maskable.svg', maskable);
  await save('safari-pinned-tab.svg', pinned);

  async function render(source, size) {
    await page.setViewportSize({ width: size, height: size });
    const data = Buffer.from(source).toString('base64');
    await page.setContent(
      `<!doctype html><body style="margin:0"><img width="${size}" height="${size}" alt="" src="data:image/svg+xml;base64,${data}">`,
    );
    await page.locator('img').evaluate((img) => img.decode());
    return page.screenshot({ omitBackground: true });
  }

  for (const size of [192, 512]) {
    await save(`icon-${size}.png`, await render(rounded, size));
    await save(`icon-maskable-${size}.png`, await render(maskable, size));
  }
  await save('apple-touch-icon.png', await render(apple, 180));

  const mobileIcon = (file, png) => writeFile(new URL('../' + file, import.meta.url), png);
  const assets = 'ios/App/App/Assets.xcassets';
  await mobileIcon(assets + '/AppIcon.appiconset/AppIcon-512@2x.png', await render(apple, 1024));
  await mobileIcon(assets + '/Splash.imageset/splash.png', await render(rounded, 360));
  const resources = 'android/app/src/main/res';
  for (const [density, size] of Object.entries({
    mdpi: 108,
    hdpi: 162,
    xhdpi: 216,
    xxhdpi: 324,
    xxxhdpi: 432,
  })) {
    await mobileIcon(
      resources + '/mipmap-' + density + '/ic_launcher_foreground.png',
      await render(maskable, size),
    );
  }

  const images = [];
  for (const size of [16, 24, 32, 48, 64, 128, 256]) {
    const png = await render(rounded, size);
    if (size === 16 || size === 32) await save(`favicon-${size}x${size}.png`, png);
    images.push({ size, png });
  }
  await save('favicon.ico', favicon(images));
} finally {
  await browser.close();
}
