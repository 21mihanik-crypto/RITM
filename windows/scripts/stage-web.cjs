/* Keep the packaged UI identical to the reviewed web UI, with no network fetch. */
const fs = require("node:fs");
const path = require("node:path");
const root = path.resolve(__dirname, "..");
const staged = path.join(root, "web");
const source = path.resolve(root, "../web");
const assets = ["index.html", "app.js", "logic.js", "style.css",
  "sw.js", "manifest.webmanifest", "icon-192.png", "icon-512.png", "apple-touch-icon.png"];
fs.mkdirSync(staged, { recursive: true });
for (const name of assets) {
  fs.copyFileSync(path.join(source, name), path.join(staged, name));
}
console.log("Staged", assets.length, "reviewed local UI assets.");
