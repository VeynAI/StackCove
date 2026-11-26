"""Collect notices from the isolated build environment into the Mac application."""
from importlib import metadata
from pathlib import Path
import re
import shutil
import sys

target = Path(sys.argv[1])
target.mkdir(parents=True, exist_ok=True)
for dist in metadata.distributions():
    package = re.sub(r"[^a-zA-Z0-9._-]", "_", dist.metadata["Name"])
    folder = target / package
    folder.mkdir(exist_ok=True)
    (folder / "METADATA.txt").write_text(dist.read_text("METADATA") or "", encoding="utf-8")
    for item in dist.files or []:
        if Path(item).name.lower().startswith(("license", "licence", "notice", "copying", "copyright")):
            source = Path(dist.locate_file(item))
            if source.is_file():
                shutil.copyfile(source, folder / (str(item).replace("/", "_")))
