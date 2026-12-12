import React, { useEffect, useRef, useState } from "react";
import { createRoot } from "react-dom/client";
import { ArrowDownToLine, Check, CircleAlert, FolderOpen, LoaderCircle, RefreshCw, Search, Smartphone, X } from "lucide-react";
import { Button } from "@/components/ui/button";
import { NativeSelect, NativeSelectOption } from "@/components/ui/native-select";
import { Divider } from "@/components/base/divider/divider";
import { host, platform, type Counts, type MissingApp, type Phone, type Result } from "./host";
import mark from "../../resources/Assets.xcassets/CoveMark.imageset/mark.svg?inline";
import "./app.css";

type Phase = "scanning" | "idle" | "choosing" | "reading" | "stopping" | "stopped" | "finished" | "failed";
const connectionHelp = platform === "Mac"
  ? "首次用 USB 连接并信任这台 Mac。开启无线同步的 iPhone 也可以通过 Wi-Fi 连接。"
  : "用 USB 连接并解锁 iPhone，在「Apple 设备」和手机上确认信任。";
const format = (n: number) => n.toLocaleString("zh-CN");

function MissingIcons({ apps }: { apps: MissingApp[] }) {
  const [query, setQuery] = useState("");
  const term = query.trim().normalize("NFKC").toLocaleLowerCase();
  const matches = apps.filter(app =>
    [app.name, app.bundleID].some(value => value.normalize("NFKC").toLocaleLowerCase().includes(term)));
  return <details className="missing">
    <summary>查看缺少的 {format(apps.length)} 个图标</summary>
    <p className="note">已保留这些 App 的名称。解锁 iPhone 并保持连接后，可以再导出一次。</p>
    <label className="lookup"><Search aria-hidden="true"/>
      <input type="search" placeholder="搜索 App 名称或 Bundle ID" aria-label="搜索缺失图标"
        value={query} onChange={event => setQuery(event.target.value)} />
    </label>
    {matches.length ? <ul tabIndex={0} aria-label="缺少图标的 App">
      {matches.map(app => <li key={app.bundleID}><span>{app.name}</span><span>{app.bundleID}</span></li>)}
    </ul> : <p className="note" role="status">没有匹配的 App</p>}
  </details>;
}

function CoveMark({ progress }: { progress: number }) {
  return <div className="specimen" aria-hidden="true">
    <svg viewBox="0 0 260 555" preserveAspectRatio="xMidYMid slice">
      {Array.from({ length: 18 }, (_, i) => {
        const x = i * 10;
        return <path key={i} className={i / 18 < progress ? "traced" : ""}
          d={`M -20 ${493 + x} C 56 ${331 + x},${245 + x * 0.75} ${441 + x * 0.5},${220 + x * 0.62} 267 S ${180 - x * 0.42} 157, ${299 - x * 0.43} -42`}/>;
      })}
    </svg>
    <img src={mark} alt=""/>
  </div>;
}

function App() {
  const [phones, setPhones] = useState<Phone[]>([]);
  const [id, setId] = useState("");
  // Keep the selection only in this window. A reconnect must not silently
  // redirect a second export to a different iPhone with the same name.
  const previousDevice = useRef("");
  const [phase, setPhase] = useState<Phase>("scanning");
  const [counts, setCounts] = useState<Counts | null>(null);
  const [result, setResult] = useState<Result | null>(null);
  const [error, setError] = useState("");
  const locked = useRef(false);
  const sequence = useRef(0);
  const active = useRef<{ token: string; stopping: boolean; done: number } | null>(null);
  const selected = phones.find(phone => phone.id === id);
  const busy = phase === "scanning" || phase === "reading" || phase === "choosing" || phase === "stopping";
  const errorText = (e: unknown) => e instanceof Error ? e.message : String(e);

  async function refresh() {
    if (locked.current) return;
    locked.current = true;
    setPhase("scanning"); setError(""); setCounts(null); setResult(null);
    try {
      const list = await (await host()).discover();
      setPhones(list);
      const preferred = previousDevice.current;
      const next = list.find(item => item.id === preferred) ?? (!preferred && list.length === 1 ? list[0] : undefined);
      if (next) previousDevice.current = next.id;
      setId(next?.id ?? "");
      setPhase("idle");
    } catch (e) {
      setPhones([]); setId(""); setError(errorText(e)); setPhase("failed");
    } finally { locked.current = false; }
  }

  useEffect(() => {
    window.stackcoveProgress = value => {
      const job = active.current;
      if (!job || job.stopping || value.token !== job.token || value.done < job.done) return;
      job.done = value.done;
      setCounts(value);
      setPhase("reading");
    };
    void refresh();
    return () => { delete window.stackcoveProgress; };
  }, []);

  async function save() {
    if (!id || locked.current) return;
    locked.current = true;
    const previous = phase, previousError = error;
    setError("");
    const token = String(++sequence.current);
    const job = { token, stopping: false, done: 0 };
    active.current = job;
    setPhase("choosing");
    try {
      const report = await (await host()).export_index(id, token);
      if (!report) { setError(previousError); setPhase(job.stopping ? "stopped" : previous); return; }
      setResult(report); setError(""); setPhase("finished");
    } catch (e) {
      setError(errorText(e)); setPhase("failed");
    } finally { active.current = null; locked.current = false; setCounts(null); }
  }

  async function stop() {
    const job = active.current;
    if (!job || job.stopping) return;
    job.stopping = true;
    setPhase("stopping");
    try { await (await host()).cancel_export(job.token); }
    catch (e) {
      if (active.current !== job) return;
      job.stopping = false;
      setError(errorText(e));
      setPhase("reading");
    }
  }

  async function reveal() {
    try { await (await host()).reveal(); }
    catch (e) { setError(errorText(e)); setPhase("failed"); }
  }

  const total = counts?.total ?? 0;
  const pct = total ? Math.min(100, Math.floor(100 * (counts?.done ?? 0) / total)) : null;
  const heading = phase === "scanning" ? "正在查找 iPhone" : phase === "choosing" ? "选择保存位置" :
    phase === "reading" ? "正在读取图标" : phase === "stopping" ? "正在停止" : phase === "stopped" ? "已停止导出" :
    phase === "finished" ? "索引已保存" :
    phase === "failed" ? "操作未完成" : selected ? "可以导出" : phones.length ? "请选择设备" : "等待连接";
  const detail = phase === "failed" ? error : phase === "finished" && result
    ? result.filename : phase === "stopped" ? "这次没有写入文件，原有索引保持不变。" :
    phase === "stopping" ? "正在关闭设备连接，请稍候。" :
    phase === "reading" ? (total ? `已检查 ${format(counts!.done)} / ${format(total)} 个 App，已取得 ${format(counts!.icons)} 张图标` : "正在获取应用清单，请保持 iPhone 连接。")
    : phase === "scanning" ? "正在检查已配对的设备…" : phase === "choosing" ? "在系统对话框中选择文件夹。" :
    selected ? "将 App 名称和可用图标保存为一个索引文件。" :
    phones.length && previousDevice.current ? "上次选择的 iPhone 已断开，请重新选择设备。" :
    phones.length ? "选择要从中读取图标的 iPhone。" : connectionHelp;

  return <div className="workbench">
    <aside className="identity">
      <div className="wordmark"><img alt="" src={mark}/><span>StackCove</span></div>
      <CoveMark progress={phase === "finished" ? 1 : (pct ?? 0) / 100}/>
    </aside>
    <main>
      <header><h1>图标索引</h1><p>从配对的 iPhone 读取 App 图标，导出到本机。</p></header>
      <div className="device-field">
        <div className="field-top"><label htmlFor="phone">配对设备</label>
          <Button variant="ghost" size="sm" onClick={refresh} disabled={busy}><RefreshCw data-icon="inline-start"/>刷新</Button>
        </div>
        <div className="select-row"><Smartphone aria-hidden="true"/><NativeSelect id="phone" value={id} disabled={busy || !phones.length}
          onChange={event => {
            previousDevice.current = event.target.value;
            setId(event.target.value); setResult(null); setCounts(null); setError(""); setPhase("idle");
          }}>
          {!id && <NativeSelectOption value="">{phones.length ? "选择 iPhone" : phase === "scanning" ? "正在查找设备…" : "未检测到 iPhone"}</NativeSelectOption>}
          {phones.map(phone => <NativeSelectOption key={phone.id} value={phone.id}>{phone.name} · {phone.id.slice(-6)}</NativeSelectOption>)}
        </NativeSelect></div>
      </div>
      <Divider/>
      <section className="activity" aria-label="导出状态" aria-busy={busy}>
        <div className="activity-title"><span className="state-icon" data-phase={phase}>
          {phase === "finished" ? <Check/> : phase === "failed" ? <CircleAlert/> : busy ? <LoaderCircle className="spin"/> : <span className="dot"/>}
        </span><h2 role="status">{heading}</h2>{pct !== null && <span className="percent">{pct}%</span>}</div>
        <p className="detail" role={phase === "failed" ? "alert" : undefined}>{detail}</p>
        {phase === "reading" && error && <p className="detail" role="alert">未能停止导出。{error}</p>}
        {(phase === "reading" || phase === "stopping") && <progress aria-label="读取进度" max={total || 1} value={total ? counts!.done : undefined}/>}
        {phase === "finished" && result && <>
          <dl className="metrics">{[[result.apps,"检测到 App"],[result.icons,"取得图标"],[result.apps-result.icons,"缺少图标"]].map(([value,label]) =>
            <div key={label}><dt>{label}</dt><dd>{format(Number(value))}</dd></div>)}</dl>
          {!result.usedDeveloperInventory && <p className="note">本次仅取得基础清单，部分系统 App 可能未列出。</p>}
          <p className="note">将文件传到 iPhone，在栈湾「设备图标」中导入。</p>
          {result.missing.length > 0 && <MissingIcons apps={result.missing}/>}
        </>}
      </section>
      <footer><Button onClick={save} disabled={!id || busy}><ArrowDownToLine data-icon="inline-start"/>{phase === "finished" ? "再次导出…" : "导出图标索引…"}</Button>
        {(phase === "reading" || phase === "stopping") && <Button variant="ghost" onClick={stop} disabled={phase === "stopping"}><X data-icon="inline-start"/>停止导出</Button>}
        {result && (phase === "finished" || phase === "stopped") && <Button variant="ghost" onClick={reveal}><FolderOpen data-icon="inline-start"/>{platform === "Mac" ? "在 Finder 中显示" : "在文件夹中显示"}</Button>}
      </footer>
    </main>
  </div>;
}
createRoot(document.getElementById("root")!).render(<App/>);
