import assert from "node:assert/strict";
import { mkdir } from "node:fs/promises";
import { resolve } from "node:path";
import { pathToFileURL } from "node:url";
import { chromium, webkit } from "playwright-core";

const output = resolve("../build/desktop-ui/previews");
await mkdir(output, { recursive: true });
const entry = pathToFileURL(resolve("dist/index.html")).href;
const phases = ["scanning", "ready", "reading", "finished", "cancel", "empty", "error", "retry"];
for (const [platform, engine] of [["Windows", chromium], ["Mac", webkit]]) {
  const executablePath = process.env[platform === "Mac" ? "STACKCOVE_TEST_WEBKIT" : "STACKCOVE_TEST_CHROME"];
  const browser = await engine.launch({ headless: true, executablePath });
  try {
    const page = await browser.newPage({ viewport: { width: 850, height: 555 } });
    const issues = [], requests = [];
    page.on("pageerror", e => issues.push(e.message));
    page.on("request", req => { if (/^https?:/.test(req.url())) requests.push(req.url()); });
    await page.addInitScript(platform => {
      window.fixture = { phones: [{ id:"test-123456", name:"测试 iPhone", connection:"USB" }],
        cancelled:false, failure:false, writes:0, reveals:0, exportId:null };
      const firstScan = new Promise(resolve => { window.finishInitialScan = resolve; });
      const api = {
        discover: async () => {
          await firstScan;
          if (window.fixture.failure) throw Error("设备已断开，请重新连接。");
          return window.fixture.phones;
        },
        export_index: async id => {
          window.fixture.writes++;
          window.fixture.exportId = id;
          if (window.fixture.cancelled) return null;
          window.stackcoveProgress({done: 24,total: 80,icons: 21});
          await new Promise(resolve => { window.finishTestExport = resolve; });
          return {apps:80,icons:71,usedDeveloperInventory:false,filename:"StackCove-iPhone.stackcoveindex"};
        },
        reveal: async () => { window.fixture.reveals++; },
      };
      if (platform === "Mac") {
        Object.defineProperty(window,"webkit",{ configurable:true, value:{messageHandlers:{stackcove:{
          postMessage: ({action,id}) => api[action](id),
        }}}});
      } else setTimeout(() => {
        window.pywebview = {api}; window.dispatchEvent(new Event("pywebviewready"));
      }, 40);
    }, platform);
    await page.goto(entry);
    const text = s => page.getByText(s,{exact:true});
    const save = page.getByRole("button",{name:/导出/});
    await text("正在查找 iPhone").waitFor();
    await page.evaluate(() => window.finishInitialScan());
    await text("可以导出").waitFor();
    assert.equal(await page.getByLabel("配对设备").inputValue(),"test-123456");
    await page.getByLabel("配对设备").focus();
    await page.keyboard.press("ArrowDown"); await page.keyboard.press("Escape");
    assert.equal(await page.getByText(/已通过.*连接|栈湾.*助手/).count(),0);
    assert.equal(await page.locator("aside").innerText(),"StackCove");
    const titleTop = await page.locator("h1").evaluate(h=>h.getBoundingClientRect().top);
    await page.screenshot({path:resolve(output,platform+"-ready.png")});
    await save.click(); await text("正在读取图标").waitFor();
    assert.equal(await page.getByRole("progressbar").getAttribute("value"),"24");
    assert.equal(await save.isDisabled(),true);
    await page.evaluate(()=>window.finishTestExport()); await text("索引已保存").waitFor();
    assert.equal(await page.locator("h1").evaluate(h=>h.getBoundingClientRect().top), titleTop);
    assert.deepEqual(await page.locator("dd").allTextContents(),["80","71","9"]);
    await page.getByRole("button",{name:/中显示/}).click();
    assert.equal(await page.evaluate(()=>window.fixture.reveals),1);
    await page.evaluate(()=>{window.fixture.cancelled=true;}); await save.click();
    await text("索引已保存").waitFor();
    assert.equal(await page.evaluate(()=>window.fixture.writes),2);
    await page.emulateMedia({colorScheme:"dark",reducedMotion:"reduce"});
    await page.screenshot({path:resolve(output,platform+"-result-dark.png")});
    assert.equal(await page.locator(".metrics div").first().evaluate(el=>getComputedStyle(el).animationName),"none");
    await page.evaluate(()=>{window.fixture.phones=[];});
    const refresh = page.getByRole("button",{name:"刷新"});
    await refresh.click(); await text("等待连接").waitFor(); assert.equal(await save.isDisabled(),true);
    await page.evaluate(()=>{window.fixture.failure=true;});
    await refresh.click(); await page.getByRole("alert").waitFor();
    await page.evaluate(()=>{window.fixture.failure=false;window.fixture.phones=[
      {id:"second-120011",name:"同名设备",connection:"Network"},
      {id:"third-120012",name:"同名设备",connection:"USB"}];});
    await refresh.click(); await text("请选择设备").waitFor();
    await page.getByLabel("配对设备").selectOption("third-120012");
    await text("可以导出").waitFor();
    await page.setViewportSize({width:410,height:510});
    assert.equal(await page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth),true);
    assert.deepEqual(issues,[]); assert.deepEqual(requests,[]);
    console.log(platform,phases.join(", "),"keyboard, dark, reduced motion, narrow, offline: OK");
  } finally { await browser.close(); }
}
