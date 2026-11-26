import React, { useEffect, useRef, useState } from "react";
import { createRoot } from "react-dom/client";
import { ArrowDownToLine, Check, CircleAlert, FolderOpen, LoaderCircle, RefreshCw, Smartphone } from "lucide-react";
import { Button } from "@/components/ui/button";
import { NativeSelect, NativeSelectOption } from "@/components/ui/native-select";
import { Divider } from "@/components/base/divider/divider";
import { host, platform, type Counts, type Phone, type Result } from "./host";
import mark from "../../resources/Assets.xcassets/CoveMark.imageset/mark.svg?inline";
import "./app.css";

type Phase = "scanning" | "idle" | "choosing" | "reading" | "finished" | "failed";
const connectionHelp = platform === "Mac"
  ? "首次用 USB 连接并信任这台 Mac。开启无线同步的 iPhone 也可以通过 Wi-Fi 连接。"
  : "用 USB 连接并解锁 iPhone，在「Apple 设备」和手机上确认信任。";
const format = (n: number) => n.toLocaleString("zh-CN");

function App() {
  const [phones, setPhones] = useState<Phone[]>([]);
  const [id, setId] = useState("");
  const [phase, setPhase] = useState<Phase>("scanning");
  const [counts, setCounts] = useState<Counts | null>(null);
  const [result, setResult] = useState<Result | null>(null);
  const [error, setError] = useState("");
  const locked = useRef(false);
  const selected = phones.find(phone => phone.id === id);
  const busy = phase === "scanning" || phase === "reading" || phase === "choosing";
  const errorText = (e: unknown) => e instanceof Error ? e.message : String(e);

  async function refresh() {
    if (locked.current) return;
    locked.current = true;
    setPhase("scanning"); setError(""); setCounts(null); setResult(null);
    try {
      const list = await (await host()).discover();
      setPhones(list);
      setId(previous => list.some(item => item.id === previous) ? previous : list.length === 1 ? list[0].id : "");
      setPhase("idle");
    } catch (e) {
      setPhones([]); setId(""); setError(errorText(e)); setPhase("failed");
    } finally { locked.current = false; }
  }

  useEffect(() => {
    window.stackcoveProgress = value => { if (locked.current) { setCounts(value); setPhase("reading"); } };
    void refresh();
    return () => { delete window.stackcoveProgress; };
  }, []);

  async function save() {
    if (!id || locked.current) return;
    locked.current = true;
    const previous = phase;
    setPhase("choosing");
    try {
      const report = await (await host()).export_index(id);
      if (!report) { setPhase(previous); return; }
      setResult(report); setError(""); setPhase("finished");
    } catch (e) {
      setError(errorText(e)); setPhase("failed");
    } finally { locked.current = false; setCounts(null); }
  }
  async function reveal() {
    try { await (await host()).reveal(); }
    catch (e) { setError(errorText(e)); setPhase("failed"); }
  }

  const total = counts?.total ?? 0;
  const pct = total ? Math.min(100, Math.floor(100 * (counts?.done ?? 0) / total)) : null;
  const heading = phase === "scanning" ? "正在查找 iPhone" : phase === "choosing" ? "选择保存位置" :
    phase === "reading" ? "正在读取图标" : phase === "finished" ? "索引已保存" :
    phase === "failed" ? "操作未完成" : selected ? "可以导出" : phones.length ? "请选择设备" : "等待连接";
  const detail = phase === "failed" ? error : phase === "finished" && result
    ? result.filename : phase === "reading" ? (total ? `已读取 ${format(counts!.done)} / ${format(total)} 个 App` : "正在获取应用清单，请保持 iPhone 连接。")
    : phase === "scanning" ? "正在检查已配对的设备…" : phase === "choosing" ? "在系统对话框中选择文件夹。" :
    selected ? "将 App 名称和可用图标保存为一个索引文件。" :
    phones.length ? "选择要从中读取图标的 iPhone。" : connectionHelp;

  return <div className="workbench">
    <aside className="identity">
      <div className="wordmark"><img alt="" src={mark}/><span>StackCove</span></div>
      <div className="specimen" aria-hidden="true">
        <div className="orbits"/><img src={mark} alt=""/>
      </div>
    </aside>
    <main>
      <header><h1>图标索引</h1><p>从 iPhone 提取 App 图标，供栈湾卡片使用。</p></header>
      <div className="device-field">
        <div className="field-top"><label htmlFor="phone">配对设备</label>
          <Button variant="ghost" size="sm" onClick={refresh} disabled={busy}><RefreshCw data-icon="inline-start"/>刷新</Button>
        </div>
        <div className="select-row"><Smartphone aria-hidden="true"/><NativeSelect id="phone" value={id} disabled={busy || !phones.length}
          onChange={event => { setId(event.target.value); setResult(null); setCounts(null); setError(""); setPhase("idle"); }}>
          {!id && <NativeSelectOption value="">{phones.length ? "选择 iPhone" : phase === "scanning" ? "正在查找设备…" : "未检测到 iPhone"}</NativeSelectOption>}
          {phones.map(phone => <NativeSelectOption key={phone.id} value={phone.id}>{phone.name} · {phone.id.slice(-6)}</NativeSelectOption>)}
        </NativeSelect></div>
      </div>
      <Divider/>
      <section className="activity" aria-label="导出状态">
        <div className="activity-title"><span className="state-icon" data-phase={phase}>
          {phase === "finished" ? <Check/> : phase === "failed" ? <CircleAlert/> : busy ? <LoaderCircle className="spin"/> : <span className="dot"/>}
        </span><h2 role="status">{heading}</h2>{pct !== null && <span className="percent">{pct}%</span>}</div>
        <p className="detail" role={phase === "failed" ? "alert" : undefined}>{detail}</p>
        {phase === "reading" && <progress aria-label="读取进度" max={total || 1} value={total ? counts!.done : undefined}/>}
        {phase === "finished" && result && <>
          <dl className="metrics">{[[result.apps,"检测到 App"],[result.icons,"取得图标"],[result.apps-result.icons,"缺少图标"]].map(([value,label]) =>
            <div key={label}><dt>{label}</dt><dd>{format(Number(value))}</dd></div>)}</dl>
          {!result.usedDeveloperInventory && <p className="note">本次仅取得基础清单，部分系统 App 可能未列出。</p>}
          <p className="note">把文件传到 iPhone，在栈湾的图标入口导入。</p>
        </>}
      </section>
      <footer><Button onClick={save} disabled={!id || busy}><ArrowDownToLine data-icon="inline-start"/>{phase === "finished" ? "再次导出…" : "导出图标索引…"}</Button>
        {phase === "finished" && <Button variant="ghost" onClick={reveal}><FolderOpen data-icon="inline-start"/>{platform === "Mac" ? "在 Finder 中显示" : "在文件夹中显示"}</Button>}
      </footer>
    </main>
  </div>;
}
createRoot(document.getElementById("root")!).render(<App/>);
