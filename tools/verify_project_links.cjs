// Offline test. Intercept new tabs so the assertions never depend on either host.
const { chromium } = require('playwright');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const root = path.resolve(__dirname,'../dist');
const projects = [
  ['GitHub','https://github.com/herobrinein/JieTu'],
  ['Gitee','https://gitee.com/herobrinein/JieTu']
];

async function check() {
  const browser = await chromium.launch();
  try {
    for(const [width,height,theme] of [[320,568,'dark'],[667,375,'light'],[1360,820,'light']]) {
      const context=await browser.newContext({viewport:{width,height},colorScheme:theme,locale:'zh-CN'});
      const page=await context.newPage();
      const errors=[];
      page.on('pageerror',e=>errors.push(e.message));
      await context.route('**/*',route=>{
        const url=new URL(route.request().url());
        if(projects.some(([,target])=>target===url.href)) {
          return route.fulfill({contentType:'text/html',body:'<title>Project</title>'});
        }
        if(url.origin!=='http://localhost')return route.abort();
        const file=path.resolve(root,'.'+(url.pathname==='/'?'/index.html':url.pathname));
        if(!file.startsWith(root+path.sep)||!fs.existsSync(file))return route.abort();
        if(url.pathname==='/app.js')return route.fulfill({contentType:'text/javascript',
          body:fs.readFileSync(file,'utf8')+'\nwindow.testAtlas=atlas;'});
        return route.fulfill({path:file});
      });
      await page.goto('http://localhost/');
      await page.waitForFunction(()=>window.testAtlas?.data.index);
      await page.click('#nationwide');
      await page.click('#settings-open');
      if(theme==='dark')await page.getByLabel('底图样式').selectOption('dark');
      const group=page.locator('.settings-links');
      assert.deepEqual(await group.locator('> *').allTextContents(),['设置项说明','数据来源','GitHub','Gitee']);
      await page.locator('.settings-content').evaluate(el=>el.scrollTop=el.scrollHeight);
      const camera=()=>page.evaluate(()=>[window.testAtlas.viewport().box,window.testAtlas.map.getZoom()]);
      const initial=await camera();
      for(const [name,url] of projects) {
        const link=group.getByRole('link',{name,exact:true});
        assert.equal(await link.getAttribute('href'),url);
        assert.equal(await link.getAttribute('target'),'_blank');
        assert.equal(await link.locator('svg').count(),1);
        assert.ok(await link.evaluate(el=>{
          const r=el.getBoundingClientRect();
          return el.relList.contains('noopener') && el.relList.contains('noreferrer') &&
            r.left>=0 && r.right<=innerWidth && el.scrollWidth<=el.clientWidth &&
            el.contains(document.elementFromPoint(r.x+r.width/2,r.y+r.height/2));
        }));
        const [tab]=await Promise.all([context.waitForEvent('page'),link.click()]);
        await tab.waitForLoadState();
        assert.equal(tab.url(),url);
        assert.ok(await tab.evaluate(()=>window.opener===null && document.referrer===''));
        await tab.close();
        assert.ok(await page.locator('#settings-dialog[open]').isVisible());
        assert.deepEqual(await camera(),initial);
      }
      assert.deepEqual(errors,[]);
      await context.close();
      console.log('Project links passed',width,height,theme);
    }
  } finally { await browser.close(); }
}
check().catch(error=>{console.error(error);process.exitCode=1});
