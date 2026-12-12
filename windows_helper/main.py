"""Native Windows window for the bundled, offline StackCove interface."""
import asyncio
import ctypes
import json
import os
import subprocess
import tempfile
import threading
from pathlib import Path


class _ExportSession:
    """The worker and the WebView cancel callback run on separate threads."""

    def __init__(self, token):
        self.token = token
        self._gate = threading.Lock()
        self._task = None
        self._cancelled = False
        self._published = False

    async def read(self, export, serial, staging, report):
        with self._gate:
            if self._cancelled:
                raise asyncio.CancelledError
            self._task = asyncio.current_task()
        try:
            return await export(serial, staging, report)
        finally:
            with self._gate:
                self._task = None

    def cancel(self):
        with self._gate:
            if self._published or self._cancelled:
                return False
            self._cancelled = True
            if self._task:
                self._task.get_loop().call_soon_threadsafe(self._task.cancel)
            return True

    def publish(self, staging, path):
        with self._gate:
            if self._cancelled:
                return False
            staging.replace(path)
            self._published = True
            return True


class DeviceActions:
    def __init__(self):
        self._window = None
        self._lock = threading.Lock()
        self._devices = set()
        self._saved = None
        self._active = None

    def discover(self):
        from backend import devices
        with self._lock:
            self._devices.clear()
            found = asyncio.run(devices())
            self._devices = {item["id"] for item in found}
            return found

    def cancel_export(self, token):
        # Never acquire the long-lived discovery/export lock here.
        active = self._active
        return bool(active and active.token == token and active.cancel())

    def export_index(self, serial, token):
        import webview
        from backend import export
        with self._lock:
            if serial not in self._devices:
                raise ValueError("请刷新并重新选择 iPhone。")
            files = self._window.create_file_dialog(webview.FileDialog.SAVE,
                save_filename="StackCove-iPhone.stackcoveindex",
                file_types=("StackCove 图标索引 (*.stackcoveindex)",))
            if not files:
                return None
            path = Path(files[0])

            def report(done, total, icons):
                if done not in (0, 1, total) and done % 8:
                    return
                data = {"done": done, "total": total, "icons": icons, "token": token}
                self._window.run_js("window.stackcoveProgress?.(" + json.dumps(data) + ")")

            job = _ExportSession(token)
            self._active = job
            try:
                report(0, 0, 0)
                # Stage beside the destination. A Stop request can win right up
                # to the atomic rename, even if the last device read just ended.
                with tempfile.TemporaryDirectory(dir=path.parent, prefix=".stackcove-") as folder:
                    staging = Path(folder) / "pending"
                    try:
                        result = asyncio.run(job.read(export, serial, staging, report))
                    except asyncio.CancelledError:
                        return None
                    if not job.publish(staging, path):
                        return None
                self._saved = path
                return {**result, "filename": path.name}
            finally:
                self._active = None

    def reveal(self):
        if self._saved and self._saved.is_file():
            subprocess.Popen("explorer.exe /select," + subprocess.list2cmdline([str(self._saved)]))
        else:
            raise FileNotFoundError("找不到刚保存的索引文件。")


def main():
    import webview
    from webview.platforms.winforms import _is_chromium
    if not _is_chromium():
        raise RuntimeError("请先安装 Microsoft Edge WebView2 运行时，再打开栈湾助手。")
    document = Path(__file__).resolve().parents[1] / "desktop_ui" / "index.html"
    api = DeviceActions()
    api._window = webview.create_window("StackCove Windows", html=document.read_text("utf-8"),
        js_api=api, width=850, height=590, min_size=(450, 480), background_color="#f8f9f5")
    webview.start(gui="edgechromium", private_mode=True, icon=str(Path(__file__).with_name("stackcove.ico")))


if __name__ == "__main__":
    if os.name == "nt":
        ctypes.windll.user32.SetProcessDPIAware()
    try:
        main()
    except Exception as error:
        ctypes.windll.user32.MessageBoxW(None, str(error), "StackCove Windows", 0x10)
