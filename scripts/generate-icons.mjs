import { readFile, writeFile } from 'node:fs/promises';
import { chromium } from '@playwright/test';

const directory = new URL('../static/icons/', import.meta.url);

const rounded = await readFile(new URL('icon.svg', directory), 'utf8');
const browser = await chromium.launch();
try {
  const page = await browser.newPage({ deviceScaleFactor: 1 });
  const { apple, maskable } = await page.evaluate((source) => {
    const svg = new DOMParser().parseFromString(source, 'image/svg+xml').documentElement;
    const mark = svg.querySelector('#mark');
    const serialize = () => svg.outerHTML.replace(/\n[ \t]*(?=\n)/g, '') + '\n';

    svg.querySelector('#tile').removeAttribute('rx');
    const apple = serialize();
    // Fit the scoreboard and trophy inside the central 80% diameter safe circle.
    mark.setAttribute('transform', 'translate(64 64) scale(.75) translate(-64 -64)');
    const maskable = serialize();

    return { apple, maskable };
  }, rounded);

  async function render(source, size, height = size) {
    await page.setViewportSize({ width: size, height });
    const data = Buffer.from(source).toString('base64');
    await page.setContent(
      `<!doctype html><body style="margin:0"><img width="${size}" height="${height}" alt="" src="data:image/svg+xml;base64,${data}">`,
    );
    await page.locator('img').evaluate((img) => img.decode());
    return page.screenshot({ omitBackground: true });
  }

  const mobileIcon = (file, png) => writeFile(new URL('../' + file, import.meta.url), png);
  const assets = 'ios/App/App/Assets.xcassets';
  await mobileIcon(assets + '/AppIcon.appiconset/AppIcon-512@2x.png', await render(apple, 1024));
  await mobileIcon(assets + '/Splash.imageset/splash.png', await render(rounded, 360));
  const resources = 'android/app/src/main/res';
  const brand = await render(rounded, 192);
  await mobileIcon(assets + '/BrandIcon.imageset/BrandIcon.png', brand);
  await mobileIcon(resources + '/drawable-nodpi/scoretrackrr.png', brand);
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
} finally {
  await browser.close();
}
