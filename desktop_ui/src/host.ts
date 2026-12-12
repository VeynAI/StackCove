export type Phone = { id: string; name: string; connection: string };
export type Counts = { token: string; done: number; total: number; icons: number };
export type MissingApp = { name: string; bundleID: string };
export type Result = { missing: MissingApp[]; apps: number; icons: number; usedDeveloperInventory: boolean; filename: string };
type Api = {
  discover(): Promise<Phone[]>;
  export_index(id: string, token: string): Promise<Result | null>;
  cancel_export(token: string): Promise<boolean>;
  reveal(): Promise<void>;
};
type MacHost = { postMessage(message: { action: keyof Api; id?: string; token?: string }): Promise<unknown> };
declare global {
  interface Window {
    webkit?: { messageHandlers?: { stackcove?: MacHost } };
    pywebview?: { api: Api };
    stackcoveProgress?: (counts: Counts) => void;
  }
}
const mac = window.webkit?.messageHandlers?.stackcove;
export const platform = mac ? "Mac" : "Windows";
export async function host(): Promise<Api> {
  if (mac) {
    return {
      discover: () => mac.postMessage({ action: "discover" }) as Promise<Phone[]>,
      export_index: (id, token) => mac.postMessage({ action: "export_index", id, token }) as Promise<Result | null>,
      cancel_export: token => mac.postMessage({ action: "cancel_export", token }) as Promise<boolean>,
      reveal: () => mac.postMessage({ action: "reveal" }) as Promise<void>,
    };
  }
  if (!window.pywebview?.api?.discover) await new Promise<void>((resolve, reject) => {
    const ready = () => { clearTimeout(timer); resolve(); };
    const timer = setTimeout(() => {
      window.removeEventListener("pywebviewready", ready);
      reject(new Error("窗口还未连接到设备服务。请重新打开栈湾助手。"));
    }, 12000);
    window.addEventListener("pywebviewready", ready, { once: true });
  });
  return window.pywebview!.api;
}
