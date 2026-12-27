#!/usr/bin/env node
/**
 * Render the documentation figures.
 *
 * Each page in docs/figures/ becomes docs/images/<name>.png, and three pictures
 * are taken of the 3D viewer. Numbers come from docs/harden.json and
 * docs/silicon/, so rerun this after scripts/extract_floorplan.py.
 *
 *   node scripts/generate_docs_graphics.cjs [name ...]
 *
 * Needs Playwright with Chromium, Python 3 with Pillow, and the Inter and
 * JetBrains Mono fonts.
 */
"use strict";

const { execFileSync } = require("node:child_process");
const { mkdtempSync, readFileSync } = require("node:fs");
const { createServer } = require("node:http");
const { tmpdir } = require("node:os");
const { extname, join, normalize } = require("node:path");
const { chromium } = require("playwright");

/** @typedef {{name: string, path: string, width: number, height: number}} Figure */

const ROOT = join(__dirname, "..");
const IMAGES = join(ROOT, "docs", "images");
const READY_MS = 40_000;
const BROWSER_ARGS = ["--use-angle=swiftshader", "--enable-unsafe-swiftshader", "--ignore-gpu-blocklist"];
const TYPES = { ".html": "text/html", ".js": "text/javascript", ".css": "text/css", ".json": "application/json", ".webp": "image/webp" };

const PAGES = [
  "hero-banner", "die-floorplan-annotated", "die-render-clean", "architecture-block-diagram", "isa-encoding-map",
  "pinout-host-reload", "framing-latency-timeline", "silicon-metrics-area-timing", "roadmap-submission-track",
];

/** @type {Figure[]} */
const FIGURES = [
  ...PAGES.map((name) => ({ name, path: `docs/figures/${name}.html`, width: 1200, height: 700 })),
  { name: "viewer-blocks", path: "site/viewer/?capture=1&view=blocks&distance=2300&y=300&x=835", width: 1200, height: 640 },
  { name: "viewer-layers", path: "site/viewer/?capture=1&view=layers&distance=3150&x=740", width: 1200, height: 740 },
  { name: "viewer-closeup", path: "site/viewer/?capture=1&view=closeup&distance=64&y=10.6", width: 1200, height: 700 },
];

/** @param {string} site directory that build_pages.py wrote @returns {Promise<import("node:http").Server>} */
function serve(site) {
  const server = createServer((request, response) => {
    const path = normalize(new URL(request.url ?? "/", "http://localhost").pathname);
    const file = path.startsWith("/site/") ? join(site, path.slice(6)) : join(ROOT, path);
    const target = file.endsWith("/") ? join(file, "index.html") : file;
    try {
      const body = readFileSync(target);
      response.writeHead(200, { "content-type": TYPES[extname(target)] ?? "application/octet-stream" }).end(body);
    } catch {
      response.writeHead(404).end();
    }
  });
  return new Promise((resolve) => { server.listen(0, "127.0.0.1", () => resolve(server)); });
}

/** @param {import("playwright").Browser} browser @param {number} port @param {Figure} figure @returns {Promise<string>} written file */
async function render(browser, port, figure) {
  const page = await browser.newPage({ viewport: { width: figure.width, height: figure.height }, deviceScaleFactor: 2 });
  const errors = [];
  page.on("pageerror", (error) => errors.push(String(error)));
  try {
    await page.goto(`http://127.0.0.1:${port}/${figure.path}`);
    await page.waitForSelector("html[data-ready=true]", { timeout: READY_MS });
    await page.evaluate(() => document.fonts.ready);
    if (errors.length > 0) throw new Error(errors.join("; "));
    const file = join(IMAGES, `${figure.name}.png`);
    const card = page.locator(".fig");
    await ((await card.count()) === 1 ? card : page).screenshot({ path: file });
    return file;
  } catch (error) {
    throw new Error(`${figure.name}: ${error instanceof Error ? error.message : String(error)} ${errors.join("; ")}`);
  } finally {
    await page.close();
  }
}

async function main() {
  const wanted = process.argv.slice(2);
  const figures = FIGURES.filter((figure) => wanted.length === 0 || wanted.includes(figure.name));
  if (figures.length === 0) throw new Error(`no such figure; choose from ${FIGURES.map((f) => f.name).join(", ")}`);
  const site = mkdtempSync(join(tmpdir(), "figures-"));
  execFileSync("python3", [join(ROOT, "scripts", "build_pages.py"), "--out", site], { stdio: "ignore" });
  const server = await serve(site);
  const browser = await chromium.launch({ args: BROWSER_ARGS });
  try {
    const { port } = server.address();
    const files = [];
    for (const figure of figures) files.push(await render(browser, port, figure));
    execFileSync("python3", [join(ROOT, "scripts", "shrink_png.py"), ...files], { stdio: "inherit" });
  } finally {
    await browser.close();
    server.close();
  }
}

main().catch((error) => {
  process.stderr.write(`${error instanceof Error ? error.message : String(error)}\n`);
  process.exitCode = 1;
});
