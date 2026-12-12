import assert from "node:assert/strict";
import { mkdir } from "node:fs/promises";
import { resolve } from "node:path";
import { pathToFileURL } from "node:url";
import { chromium, webkit } from "playwright-core";

const output = resolve("../build/desktop-ui/previews");
await mkdir(output, { recursive: true });
const entry = pathToFileURL(resolve("dist/index.html")).href;
const phases = ["scanning", "ready", "reading", "finished", "cancel", "stop", "late progress", "missing search", "different phone", "empty", "error", "retry"];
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
        export_index: async (id, token) => {
          window.fixture.token = token;
          window.fixture.stopped = false;
          window.fixture.writes++;
          window.fixture.exportId = id;
          if (window.fixture.cancelled) return null;
          window.stackcoveProgress({token, done: 24,total: 80,icons: 21});
          await new Promise(resolve => { window.finishTestExport = resolve; });
          if (window.fixture.stopped) return null;
          return {apps:80,icons:71,usedDeveloperInventory:false,filename:"StackCove-iPhone.stackcoveindex",
            missing:Array.from({length:9}, (_,i)=>({name:i<2?"认证":("应用 "+i),bundleID:"dev.example."+i}))};
        },
        cancel_export: async token => {
          if (token !== window.fixture.token) throw Error("stale stop");
          window.fixture.stopped = true;
          window.finishTestExport();
          return true;
        },
        reveal: async () => { window.fixture.reveals++; },
      };
      if (platform === "Mac") {
        Object.defineProperty(window,"webkit",{ configurable:true, value:{messageHandlers:{stackcove:{
          postMessage: ({action,id,token}) => action === "cancel_export" ? api[action](token) : api[action](id,token),
        }}}});
      } else setTimeout(() => {
        window.pywebview = {api}; window.dispatchEvent(new Event("pywebviewready"));
      }, 40);
    }, platform);
    await page.goto(entry);
    const text = s => page.getByText(s,{exact:true});
    const save = page.getByRole("button",{name:/^导出图标索引|^再次导出/});
    await text("正在查找 iPhone").waitFor();
    await page.evaluate(() => window.finishInitialScan());
    await text("可以导出").waitFor();
    assert.equal(await page.getByLabel("配对设备").inputValue(),"test-123456");
    await page.getByLabel("配对设备").focus();
    await page.keyboard.press("ArrowDown"); await page.keyboard.press("Escape");
    assert.equal(await page.getByText(/已通过.*连接|栈湾.*助手/).count(),0);
    assert.equal(await page.locator("aside").innerText(),"StackCove");
    const titleTop = await page.locator("h1").evaluate(h=>h.getBoundingClientRect().top);
    await page.screenshot({animations:"disabled",path:resolve(output,platform+"-ready.png")});
    await save.click(); await text("正在读取图标").waitFor();
    assert.equal(await page.getByRole("progressbar").getAttribute("value"),"24");
    assert.equal(await save.isDisabled(),true);
    await page.evaluate(()=>window.stackcoveProgress({token:"old",done:70,total:80,icons:40}));
    await page.evaluate(()=>window.stackcoveProgress({token:window.fixture.token,done:16,total:80,icons:13}));
    assert.equal(await page.getByRole("progressbar").getAttribute("value"),"24");
    await page.screenshot({animations:"disabled",path:resolve(output,platform+"-reading.png")});
    await page.evaluate(()=>window.finishTestExport()); await text("索引已保存").waitFor();
    assert.equal(await page.locator("h1").evaluate(h=>h.getBoundingClientRect().top), titleTop);
    assert.deepEqual(await page.locator("dd").allTextContents(),["80","71","9"]);
    assert.equal(await page.evaluate(()=>document.documentElement.scrollHeight<=innerHeight),true, "result must fit the default window");
    await page.screenshot({animations:"disabled",path:resolve(output,platform+"-result.png")});
    await page.locator("summary").focus();
    await page.keyboard.press("Enter");
    await page.getByLabel("搜索缺失图标").fill("认证");
    assert.equal(await page.locator(".missing li").count(),2);
    await page.getByLabel("搜索缺失图标").fill("EXAMPLE.0");
    assert.equal(await page.locator(".missing li").count(),1);
    await page.getByLabel("搜索缺失图标").fill("not present");
    await text("没有匹配的 App").waitFor();
    await page.locator("summary").click();
    await page.getByRole("button",{name:/中显示/}).click();
    assert.equal(await page.evaluate(()=>window.fixture.reveals),1);
    await page.evaluate(()=>{window.fixture.cancelled=true;}); await save.click();
    await text("索引已保存").waitFor();
    assert.equal(await page.evaluate(()=>window.fixture.writes),2);
    await page.emulateMedia({colorScheme:"dark",reducedMotion:"reduce"});
    await page.screenshot({animations:"disabled",path:resolve(output,platform+"-result-dark.png")});
    assert.equal(await page.locator(".metrics div").first().evaluate(el=>getComputedStyle(el).animationName),"none");
    await page.evaluate(()=>{window.fixture.cancelled=false;});
    await save.click();
    await page.getByRole("button",{name:"停止导出"}).click();
    await text("已停止导出").waitFor();
    assert.equal(await save.isEnabled(),true);
    assert.equal(await page.getByRole("progressbar").count(),0);
    await page.evaluate(()=>window.stackcoveProgress({token:window.fixture.token,done:80,total:80,icons:71}));
    await text("已停止导出").waitFor();
    await page.evaluate(()=>{window.fixture.phones=[];});
    const refresh = page.getByRole("button",{name:"刷新"});
    await refresh.click(); await text("等待连接").waitFor(); assert.equal(await save.isDisabled(),true);
    // A single, identically named replacement is not the previously selected phone.
    await page.evaluate(()=>{window.fixture.phones=[{id:"replacement-000101",name:"测试 iPhone",connection:"USB"}];});
    await refresh.click(); await text("请选择设备").waitFor();
    assert.equal(await page.getByLabel("配对设备").inputValue(),"");
    assert.equal(await save.isDisabled(),true);
    await text("上次选择的 iPhone 已断开，请重新选择设备。").waitFor();
    await page.evaluate(()=>{window.fixture.phones=[{id:"test-123456",name:"测试 iPhone",connection:"Network"}];});
    await refresh.click(); await text("可以导出").waitFor();
    assert.equal(await page.getByLabel("配对设备").inputValue(),"test-123456");
    await page.evaluate(()=>{window.fixture.failure=true;});
    await refresh.click(); await page.getByRole("alert").waitFor();
    await page.evaluate(()=>{window.fixture.failure=false;window.fixture.phones=[
      {id:"second-120011",name:"同名设备",connection:"Network"},
      {id:"third-120012",name:"同名设备",connection:"USB"}];});
    await refresh.click(); await text("请选择设备").waitFor();
    await page.getByLabel("配对设备").selectOption("third-120012");
    await text("可以导出").waitFor();
    await page.setViewportSize({width:390,height:510});
    await save.click();
    await text("正在读取图标").waitFor();
    assert.equal(await page.evaluate(()=>window.fixture.exportId),"third-120012");
    await page.evaluate(()=>window.finishTestExport());
    await page.locator("summary").click();
    await page.getByLabel("搜索缺失图标").fill("dev");
    await page.screenshot({animations:"disabled",path:resolve(output,platform+"-narrow.png"),fullPage:true});
    assert.equal(await page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth),true);
    assert.deepEqual(issues,[]); assert.deepEqual(requests,[]);
    console.log(platform,phases.join(", "),"keyboard, dark, reduced motion, narrow, offline: OK");
  } finally { await browser.close(); }
}
