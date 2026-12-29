/** Offline browser regressions for the application overlays. Run from the web branch
 * after installing Playwright and Chromium. No map service credentials are used.
 */
const { chromium } = require('playwright');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const root = path.resolve(__dirname, '../dist');
const south = ['东沙群岛','西沙群岛','中沙群岛','南沙群岛','黄岩岛','曾母暗沙'];
const east = ['钓鱼岛','赤尾屿'];
const cities = ['台北市','新北市','桃园市','台中市','台南市','高雄市'];

async function check() {
  const browser = await chromium.launch({args:['--enable-unsafe-swiftshader']});
  try {
    const page = await browser.newPage({locale:'zh-CN'});
    const errors = [];
    page.on('pageerror', e => errors.push(e.message));
    // Observe the actual canvas and Leaflet camera. The shipped app exposes no test API.
    await page.route('**/*', route => {
      const url = new URL(route.request().url());
      if (url.origin !== 'http://localhost') return route.abort();
      const file = path.resolve(root, '.' + (url.pathname === '/' ? '/index.html' : url.pathname));
      if (!file.startsWith(root + path.sep) || !fs.existsSync(file)) return route.abort();
      if (url.pathname === '/app.js') {
        return route.fulfill({contentType:'text/javascript', body:fs.readFileSync(file,'utf8') + '\nwindow.testAtlas = atlas;'});
      }
      return route.fulfill({path:file});
    });
    await page.addInitScript(() => {
      const canvas = CanvasRenderingContext2D.prototype;
      const observations = new WeakMap();
      for (const op of ['clearRect','fillText','arc']) {
        const original = canvas[op];
        canvas[op] = function(...args) {
          if (this.canvas.classList.contains('boundary-canvas')) {
            if (!observations.has(this) || op === 'clearRect') observations.set(this,{text:[],arcs:[]});
            const frame = observations.get(this);
            if (op === 'fillText') frame.text.push(args[0]);
            if (op === 'arc') frame.arcs.push(args.slice(0,3));
            window.lastDraw = frame;
          }
          return original.apply(this, args);
        };
      }
    });
    async function load(width, height) {
      await page.setViewportSize({width,height});
      await page.goto('http://localhost/', {waitUntil:'domcontentloaded'});
      await page.waitForFunction(() => window.testAtlas?.data?.places?.length && document.querySelector('#scale-value').textContent);
    }
    async function rendered(names) {
      try {
        await page.waitForFunction(names => names.every(n => window.lastDraw?.text.includes(n)), names, {timeout:12000});
      } catch (e) {
        const actual = await page.evaluate(() => window.lastDraw?.text ?? []);
        throw new Error('Expected ' + names.join(', ') + ', got ' + actual.join(', '), {cause:e});
      }
    }
    async function search(code) {
      await page.click('#search-open');
      await page.fill('#search-input',code);
      await page.locator('#search-results button').first().click();
      await page.waitForFunction(id => window.testAtlas.selection?.region?.id === id, code);
    }
    async function nationwide(level, measuring) {
      await page.waitForFunction(([level, measuring]) => {
        const a = window.testAtlas;
        return a.payload.levels.includes(level) && !!a.measurement === measuring &&
          a.isOverview() && a.separateOverview(a.viewport().box);
      }, [level, measuring]);
      await rendered([...east,...south]);
      assert.equal(await page.locator('#map').getAttribute('data-inset'), null);
    }
    await load(1340,800);
    await page.click('#nationwide');
    await nationwide(0,false);
    await page.click('#measure');
    await nationwide(0,true);
    await page.click('#measure');
    await nationwide(0,false);
    for (const [title,level] of [['地市级',1],['区县级',2],['随缩放切换',0]]) {
      await page.click('#layers-open');
      await page.locator('#layer-menu button').filter({hasText:title}).first().click();
      await nationwide(level,false);
    }
    console.log('National overview, measurement and manual tiers passed');
    async function move(lat,lng,zoom) {
      await page.evaluate(([lat,lng,z]) => window.testAtlas.map.setView([lat,lng],z,{animate:false}) && true, [lat,lng,zoom]);
    }
    await move(18.25,109.6,7);
    await page.waitForSelector('#map[data-inset="南海诸岛"]');
    await rendered(south);
    await move(19.5,110.1,10);
    await page.waitForSelector('#map[data-inset]',{state:'detached'});
    for (const code of ['460000','460300']) {
      await search(code);
      await rendered(south);
      assert.equal(await page.locator('#map').getAttribute('data-inset'),null);
    }
    console.log('Hainan, Sansha and inset transitions passed');
    for (const [width,height] of [[320,568],[390,844],[667,375],[844,390],[1024,768],[1536,864]]) {
      await load(width,height);
      await search('710000');
      await rendered([...east,...cities]);
      await page.locator('.legend-card').filter({hasText:'地级行政中心'}).waitFor({state:'visible'});
      const text = await page.locator('.legend-card').innerText();
      for (const key of ['省级行政中心','地级行政中心']) assert.ok(text.includes(key),text);
      const symbols = await page.evaluate(() => {
        const atlas = window.testAtlas;
        return atlas.data.places.filter(p => p.rank).map(p => {
          const [x,y] = atlas.drawingTransform()(p.lon,p.lat);
          return window.lastDraw.arcs.filter(([a,b]) => Math.hypot(a-x,b-y) < 0.1).length;
        });
      });
      assert.deepEqual(symbols,[2,1,1,1,1,1], width+" × "+height+" symbols");
      console.log('Taiwan city symbols, key and offshore labels passed',width,height);
    }
    assert.deepEqual(errors,[]);
  } finally {
    await browser.close();
  }
}
check().catch(error => {console.error(error);process.exitCode=1;});
