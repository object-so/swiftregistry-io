import { copyFileSync, mkdirSync, readFileSync, readdirSync, lstatSync, writeFileSync } from "node:fs";
import { dirname, join, resolve } from "node:path";
import { documents } from "./routes.mjs";
import { template } from "./template.mjs";

// Input is one clean, completed standalone web build. Never copy the entire app tree.
const [web, dest] = process.argv.slice(2);
if (!web || !dest) throw Error("Usage: node prepare.mjs WEB NEW_OUTPUT_DIRECTORY");
const build = resolve(web, ".next");
const manifest = JSON.parse(readFileSync(join(build, "prerender-manifest.json"), "utf8"));
const id = readFileSync(join(build, "BUILD_ID"), "utf8").trim();
if (manifest.version !== 4 || !/^[a-zA-Z0-9_-]+$/.test(id)) throw Error("Unsupported build");
mkdirSync(dest); // Never merge stale artifacts.
const files = [];
function include(source, key, type) {
  if (!lstatSync(source).isFile()) throw Error(key);
  const target = join(dest, "objects", key);
  mkdirSync(dirname(target), { recursive: true });
  copyFileSync(source, target);
  files.push({ key, type });
}
for (const path of documents) {
  const entry = manifest.routes[path];
  const source = join(build, "server/app", path + ".html");
  const html = readFileSync(source, "utf8");
  if (entry?.routeType !== "page" || entry.compute !== "static" || entry.response !== "complete" ||
      entry.initialRevalidateSeconds !== false || entry.srcRoute !== "/[locale]" + path.slice(3) ||
      entry.htmlSize !== Buffer.byteLength(html) || !html.includes('<html lang="' + path.slice(1, 3) + '"') ||
      !html.includes('rel="canonical" href="https://swiftregistry.io' + path + '"') ||
      !/<h1[ >]/.test(html) || !/<main[ >]/.test(html) || html.includes("__next_error__")) {
    throw Error("Not a complete public document: " + path);
  }
  include(source, "html" + path + ".html", "text/html; charset=utf-8");
}
const types = { js: "text/javascript", css: "text/css", woff2: "font/woff2", png: "image/png" };
for (const [root, prefix] of [[join(build, "static"), "_next/static"], [join(web, "public/fonts"), "fonts"], [join(web, "public/brand"), "brand"]]) {
  for (const name of readdirSync(root, { recursive: true })) {
    if (!/^[a-zA-Z0-9_/-]+\.(js|css|woff2|png)$/.test(name)) continue;
    include(join(root, name), prefix + "/" + name, types[name.split(".").pop()]);
  }
}
for (const type of Object.values(types)) if (!files.some(file => file.type === type)) throw Error(type);
writeFileSync(join(dest, "distribution.json"), JSON.stringify(template(id), null, 2));
writeFileSync(join(dest, "manifest.json"), JSON.stringify({ id, files }, null, 2));
