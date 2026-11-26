"""Build the portable Windows x64 ZIP on Windows or macOS with uv."""
import argparse
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import zipfile

HERE = Path(__file__).resolve().parent
ROOT = HERE.parent
WORK = ROOT / "build/windows"
PYTHON = "cpython-3.13.14-windows-x86_64-none"
ARCHIVE = ROOT / "delivery/StackCove-Windows-x64.zip"


def run(*args, cwd=ROOT):
    subprocess.run([str(a) for a in args], check=True, cwd=cwd)


def build(launcher):
    WORK.mkdir(parents=True, exist_ok=True)
    ARCHIVE.parent.mkdir(exist_ok=True)
    npm = shutil.which("npm")
    if not npm:
        raise RuntimeError("Node.js and npm are required to build the desktop interface.")
    run(npm, "ci", "--no-audit", "--no-fund", cwd=ROOT / "desktop_ui")
    run(npm, "run", "build", cwd=ROOT / "desktop_ui")
    run("uv", "python", "install", PYTHON, "--install-dir", WORK / "python", "--no-bin")
    interpreter = WORK / "python" / PYTHON
    with tempfile.TemporaryDirectory(dir=WORK) as scratch:
        stage = Path(scratch) / "StackCove Windows"
        runtime = stage / "runtime"
        # Keep the Python distribution's Tcl/Tk, DLLs and third-party notices.
        shutil.copytree(interpreter, runtime, ignore=shutil.ignore_patterns(
            "__pycache__", "*.pyc", "site-packages", "python", ".lock", ".gitignore"))
        target = runtime / "Lib/site-packages"
        run("uv", "pip", "install", "--python", "3.13", "--python-version", "3.13.14",
            "--python-platform", "x86_64-pc-windows-msvc", "--only-binary", ":all:",
            "--no-binary", "proxy-tools", "--link-mode", "copy", "--target", target, "-r", HERE / "requirements.lock")
        # Console entry points generated on the build OS are not part of the application.
        launchers = target / ("Scripts" if os.name == "nt" else "bin")
        if launchers.is_dir():
            shutil.rmtree(launchers)
        for directory, files in (
            ("mac_helper", ["reader.py"]),
            ("windows_helper", ["main.py", "backend.py", "stackcove.ico", "Launcher.cs",
                                "build.py", "requirements.lock", "test_windows.py"]),
        ):
            dest = stage / "app" / directory
            dest.mkdir(parents=True)
            for file in files:
                shutil.copy2(ROOT / directory / file, dest / file)
        ui = stage / "app/desktop_ui"
        ui.mkdir()
        shutil.copy2(ROOT / "desktop_ui/dist/index.html", ui)
        shutil.copytree(ROOT / "desktop_ui/licenses", ui / "licenses")
        shutil.copy2(ROOT / "desktop_ui/dist/ui-licenses.md", ui / "licenses")
        shutil.copy2(HERE / "README.md", stage / "README.md")
        shutil.copy2(ROOT / "LICENSE", stage / "StackCove-LICENSE.txt")
        exe = stage / "StackCove Windows.exe"
        if launcher:
            shutil.copy2(launcher, exe)
        else:
            compiler = Path(os.environ["WINDIR"]) / "Microsoft.NET/Framework64/v4.0.30319/csc.exe"
            run(compiler, "/nologo", "/target:winexe", "/platform:x64", "/optimize+", "/codepage:65001",
                "/reference:System.Windows.Forms.dll", "/win32icon:" + str(HERE / "stackcove.ico"),
                "/out:" + str(exe), HERE / "Launcher.cs")
        out = Path(scratch) / "package.zip"
        with zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED, compresslevel=6) as archive:
            for file in sorted(stage.rglob("*")):
                if file.is_file():
                    archive.write(file, file.relative_to(stage.parent))
        with zipfile.ZipFile(out) as archive:
            if archive.testzip() is not None:
                raise ValueError("ZIP integrity check failed")
        out.replace(ARCHIVE)
    print(ARCHIVE)


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--launcher", type=Path, help="native launcher compiled from Launcher.cs on Windows")
    args = parser.parse_args()
    if os.name != "nt" and not args.launcher:
        parser.error("on a non-Windows builder, supply the Windows-compiled --launcher")
    build(args.launcher)
