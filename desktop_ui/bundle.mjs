import { readFile, writeFile } from "node:fs/promises";
const js = await readFile("dist/app.js", "utf8");
const css = await readFile("dist/app.css", "utf8");
// Both embedded views load this document locally. No network origin or asset server is required.
const page = `<!doctype html><html lang="zh-Hans"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<meta http-equiv="Content-Security-Policy" content="default-src 'none'; script-src 'unsafe-inline' 'unsafe-eval'; style-src 'unsafe-inline'; img-src data:; base-uri 'none'; form-action 'none'">
<title>StackCove</title><style>${css}</style></head><body><div id="root"></div><script>${js.replace(/<\/script/gi, "<\\/script")}</script></body></html>`;
await writeFile("dist/index.html", page);
