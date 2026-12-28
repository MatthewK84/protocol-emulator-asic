/** Page logic: load the data, build the controls, draw on demand. */
import { groundPoint, orbit, pan, viewProjection, zoom } from "./camera.js";
import { Renderer } from "./gl.js";
import { project } from "./math.js";
import { blocksScene, cellsOf, closeupScene, layersScene } from "./scenes.js";

/** @typedef {import("./scenes.js").Scene} Scene */
/** @typedef {import("./scenes.js").Part} Part */
/** @typedef {import("./scenes.js").Cell} Cell */
/** @typedef {{scene: Scene, camera: import("./camera.js").Camera, spread: number, hidden: ReadonlySet<string>}} View */

const FULL_VIEWER = "https://gds-viewer.tinytapeout.com/";
// Phones and tablets limit the memory of one page, and the full chip needs more than that.
const TOUCH_SCREEN = "(hover: none) and (pointer: coarse)";
const PDK = "ihp-sg13cmos5l";
const KEY_STEP = 40;
const WIDE_ASPECT = 1.5;
const LABEL_WIDTH = 120;
const LABEL_HEIGHT = 48;

/** @param {string} id @returns {HTMLElement} */
function element(id) {
  const found = document.getElementById(id);
  if (found === null) throw new Error(`missing #${id}`);
  return found;
}

/** @param {string} token @returns {[number, number, number]} color token as 0..1 channels */
function color(token) {
  const text = getComputedStyle(document.documentElement).getPropertyValue(token).trim().slice(1);
  return /** @type {[number, number, number]} */ ([0, 2, 4].map((i) => parseInt(text.slice(i, i + 2), 16) / 255));
}

/** @param {string} path @returns {Promise<Response>} */
async function load(path) {
  const response = await fetch(path);
  if (!response.ok) throw new Error(`${path}: ${response.status}`);
  return response;
}

/** @param {Renderer} renderer @param {Scene[]} scenes @returns {Promise<Map<string, WebGLTexture>>} */
async function loadTextures(renderer, scenes) {
  const names = scenes.flatMap((scene) => scene.parts.flatMap((p) => (p.texture ? [p.texture] : [])));
  const entries = await Promise.all(names.map(async (name) => {
    const blob = await (await load(`data/layers/${name}.webp`)).blob();
    return /** @type {[string, WebGLTexture]} */ ([name, renderer.texture(await createImageBitmap(blob))]);
  }));
  return new Map(entries);
}

/** Step back when the canvas is narrow, so the die still fits. @param {import("./camera.js").Camera} camera @param {HTMLCanvasElement} canvas */
const fitted = (camera, canvas) => ({
  ...camera, distance: camera.distance * Math.max(1, WIDE_ASPECT * canvas.clientHeight / canvas.clientWidth),
});

/** Height of a part once the layers are pulled apart. @param {View} view @param {Part} p */
const liftOf = (view, p) => p.level * view.spread;

/** @param {Renderer} renderer @param {Map<string, import("./gl.js").Boxes>} meshes @param {Map<string, WebGLTexture>} textures @param {View} view */
function draw(renderer, meshes, textures, view) {
  renderer.begin(color("--bg-app"));
  const matrix = viewProjection(fitted(view.camera, renderer.canvas), renderer.canvas.width / renderer.canvas.height);
  view.scene.parts.filter((p) => !view.hidden.has(p.key)).forEach((p) => {
    const mesh = meshes.get(`${view.scene.key}/${p.key}`);
    if (mesh !== undefined) renderer.drawBoxes(mesh, matrix, color(p.token), liftOf(view, p));
    const layer = textures.get(p.texture ?? "");
    if (layer !== undefined) renderer.drawSheet(layer, matrix, color(p.token), liftOf(view, p), view.scene.size, p.strength);
  });
  return matrix;
}

/** @param {Part} p @returns {HTMLElement} */
function labelNode(p) {
  const node = document.createElement("div");
  node.className = `label ${p.kind}`;
  node.style.setProperty("--mark", `var(${p.token})`);
  const name = document.createElement("strong");
  name.textContent = p.name;
  const detail = document.createElement("span");
  detail.textContent = p.detail;
  node.append(name, detail);
  return node;
}

/** Move a label down when it would cover one above it. @param {import("./math.js").Spot[]} points @returns {import("./math.js").Spot[]} */
function separate(points) {
  const spots = [...points];
  const order = points.map((_, i) => i).sort((a, b) => points[a].y - points[b].y);
  order.forEach((index, rank) => {
    const above = order.slice(0, rank).map((i) => spots[i])
      .filter((s) => Math.abs(s.x - points[index].x) < LABEL_WIDTH && points[index].y - s.y < LABEL_HEIGHT);
    const lowest = Math.max(points[index].y, ...above.map((s) => s.y + LABEL_HEIGHT));
    spots[index] = { ...points[index], y: lowest };
  });
  return spots;
}

/** @param {View} view @param {Float32Array} matrix @param {HTMLElement} host @param {HTMLCanvasElement} canvas */
function placeLabels(view, matrix, host, canvas) {
  const shown = view.scene.parts.filter((p) => p.labeled && !view.hidden.has(p.key));
  const points = shown.map((p) => project(matrix, [p.at[0], p.at[1], p.at[2] + liftOf(view, p)], canvas.clientWidth, canvas.clientHeight));
  const spots = separate(points);
  const nodes = shown.map((p, i) => {
    const at = spots[i];
    const node = labelNode(p);
    node.hidden = !at.visible;
    node.style.left = `${at.x}px`;
    node.style.top = `${at.y}px`;
    return node;
  });
  host.replaceChildren(...nodes);
}

/** @param {Part} p @param {boolean} shown @param {(key: string) => void} toggle @returns {HTMLElement} */
function legendRow(p, shown, toggle) {
  const row = document.createElement("label");
  row.className = "legend-row";
  const box = document.createElement("input");
  box.type = "checkbox";
  box.checked = shown;
  box.addEventListener("change", () => toggle(p.key));
  const swatch = document.createElement("i");
  swatch.style.background = `var(${p.token})`;
  const name = document.createElement("span");
  name.textContent = p.name;
  const detail = document.createElement("small");
  detail.textContent = p.detail;
  row.append(box, swatch, name, detail);
  return row;
}

/** @param {Cell[]} cells @param {[number, number]} at @returns {Cell | undefined} */
const cellAt = (cells, [x, y]) => cells.find((c) => x >= c.x && x <= c.x + c.w && y >= c.y && y <= c.y + c.h);

/** @param {string} name @returns {string} master name without the PDK prefix */
const shortMaster = (name) => name.replace("sg13cmos5l_", "").replace("RM_IHPSG13_1P_", "SRAM ");

/** @param {URLSearchParams} query @param {Scene} scene @returns {View} */
function firstView(query, scene) {
  const number = (key, fallback) => (query.has(key) ? Number(query.get(key)) : fallback);
  const { camera } = scene;
  const target = /** @type {import("./math.js").Vec3} */ (["x", "y", "z"].map((axis, i) => number(axis, camera.target[i])));
  return {
    scene, hidden: new Set((query.get("hide") ?? "").split(",").filter(Boolean)),
    spread: number("spread", scene.spread?.start ?? 0),
    camera: { yaw: number("yaw", camera.yaw), pitch: number("pitch", camera.pitch), distance: number("distance", camera.distance), target },
  };
}

/** @param {HTMLCanvasElement} canvas @param {() => View} get @param {(view: View) => void} set */
function bindPointer(canvas, get, set) {
  /** @type {Map<number, PointerEvent>} */
  const down = new Map();
  canvas.addEventListener("pointerdown", (event) => { down.set(event.pointerId, event); canvas.setPointerCapture(event.pointerId); });
  const release = (event) => { down.delete(event.pointerId); };
  canvas.addEventListener("pointerup", release);
  canvas.addEventListener("pointercancel", release);
  canvas.addEventListener("contextmenu", (event) => event.preventDefault());
  canvas.addEventListener("pointermove", (event) => {
    const last = down.get(event.pointerId);
    if (last === undefined) return;
    const other = [...down.values()].find((e) => e.pointerId !== event.pointerId);
    const dx = event.clientX - last.clientX;
    const dy = event.clientY - last.clientY;
    down.set(event.pointerId, event);
    const view = get();
    if (other !== undefined) {
      const span = (e) => Math.hypot(e.clientX - other.clientX, e.clientY - other.clientY) || 1;
      set({ ...view, camera: zoom(view.camera, span(last) / span(event), view.scene.size[0]) });
    } else if (event.shiftKey || (event.buttons & 2) !== 0) {
      set({ ...view, camera: pan(view.camera, dx, dy, canvas.clientHeight) });
    } else {
      set({ ...view, camera: orbit(view.camera, dx, dy) });
    }
  });
  canvas.addEventListener("wheel", (event) => {
    event.preventDefault();
    const view = get();
    set({ ...view, camera: zoom(view.camera, Math.exp(event.deltaY * 0.001), view.scene.size[0]) });
  }, { passive: false });
}

/** @param {HTMLCanvasElement} canvas @param {() => View} get @param {(view: View) => void} set */
function bindKeys(canvas, get, set) {
  const size = () => get().scene.size[0];
  /** @type {Record<string, (camera: import("./camera.js").Camera) => import("./camera.js").Camera>} */
  const moves = {
    ArrowLeft: (c) => orbit(c, KEY_STEP, 0), ArrowRight: (c) => orbit(c, -KEY_STEP, 0),
    ArrowUp: (c) => orbit(c, 0, KEY_STEP), ArrowDown: (c) => orbit(c, 0, -KEY_STEP),
    "+": (c) => zoom(c, 0.85, size()), "=": (c) => zoom(c, 0.85, size()), "-": (c) => zoom(c, 1.18, size()),
  };
  canvas.addEventListener("keydown", (event) => {
    const move = moves[event.key];
    if (move === undefined) return;
    event.preventDefault();
    set({ ...get(), camera: move(get().camera) });
  });
}

/** @param {HTMLCanvasElement} canvas @param {() => View} get @param {Cell[]} cells @param {{name: string}[]} blocks */
function bindReadout(canvas, get, cells, blocks) {
  const output = element("readout");
  canvas.addEventListener("pointermove", (event) => {
    const view = get();
    if (!view.scene.pick || event.buttons !== 0) return;
    const nx = event.offsetX / canvas.clientWidth * 2 - 1;
    const ny = 1 - event.offsetY / canvas.clientHeight * 2;
    const at = groundPoint(fitted(view.camera, canvas), nx, ny, canvas.clientWidth / canvas.clientHeight, 7);
    const cell = at === null ? undefined : cellAt(cells, at);
    output.textContent = cell === undefined ? "Point at a cell to name it"
      : `${blocks[cell.block].name}  ·  ${shortMaster(cell.master)}  ·  (${cell.x.toFixed(2)}, ${cell.y.toFixed(2)}) µm`;
  });
}

/** @param {View} view @param {(view: View) => void} set */
function showPanel(view, set) {
  element("note").textContent = view.scene.note;
  const toggle = (key) => {
    const hidden = new Set(view.hidden);
    if (!hidden.delete(key)) hidden.add(key);
    set({ ...view, hidden });
  };
  const listed = view.scene.parts.filter((p) => !["die", "grid"].includes(p.key));
  element("legend").replaceChildren(...[...listed].reverse().map((p) => legendRow(p, !view.hidden.has(p.key), toggle)));
  const slider = /** @type {HTMLInputElement} */ (element("spread"));
  element("spread-field").hidden = view.scene.spread === null;
  slider.max = String(view.scene.spread?.max ?? 1);
  slider.step = String((view.scene.spread?.max ?? 1) / 200);
  slider.value = String(view.spread);
  element("readout").textContent = view.scene.pick ? "Point at a cell to name it" : "";
  document.querySelectorAll("[data-view]").forEach((node) => {
    node.setAttribute("aria-pressed", String(node.getAttribute("data-view") === view.scene.key));
  });
}

/** @param {Renderer} renderer @param {Scene[]} scenes */
function uploadBoxes(renderer, scenes) {
  return new Map(scenes.flatMap((scene) => scene.parts.flatMap((p) => (
    p.instances === undefined ? [] : [/** @type {[string, import("./gl.js").Boxes]} */ ([`${scene.key}/${p.key}`, renderer.boxes(p.instances)])]
  ))));
}

function linkFullViewer() {
  const light = window.matchMedia(TOUCH_SCREEN).matches;
  const model = new URL(light ? "../tinytapeout-light.oas" : "../tinytapeout.oas", window.location.href).href;
  const link = /** @type {HTMLAnchorElement} */ (element("full-viewer"));
  if (light) link.textContent = "Simplified chip in the Tiny Tapeout viewer";
  link.href = `${FULL_VIEWER}?pdk=${encodeURIComponent(PDK)}&model=${encodeURIComponent(model)}`;
}

/** @param {Scene[]} scenes @param {() => View} get @param {(view: View) => void} set */
function bindControls(scenes, get, set) {
  const none = new URLSearchParams();
  document.querySelectorAll("[data-view]").forEach((node) => node.addEventListener("click", () => {
    const scene = scenes.find((s) => s.key === node.getAttribute("data-view"));
    if (scene !== undefined) set(firstView(none, scene));
  }));
  element("reset").addEventListener("click", () => set(firstView(none, get().scene)));
  element("spread").addEventListener("input", (event) => {
    set({ ...get(), spread: Number(/** @type {HTMLInputElement} */ (event.target).value) });
  });
}

async function main() {
  const query = new URLSearchParams(window.location.search);
  document.documentElement.classList.toggle("capture", query.has("capture"));
  element("labels").hidden = query.get("labels") === "0";
  linkFullViewer();
  const canvas = /** @type {HTMLCanvasElement} */ (element("scene"));
  const [plan, closeup] = await Promise.all(["floorplan", "closeup"].map(async (name) => (await load(`data/${name}.json`)).json()));
  const cells = cellsOf(plan);
  const scenes = [blocksScene(plan, cells), layersScene(plan, cells), closeupScene(closeup)];
  const renderer = new Renderer(canvas);
  const meshes = uploadBoxes(renderer, scenes);
  const textures = await loadTextures(renderer, scenes);
  let view = firstView(query, scenes.find((s) => s.key === query.get("view")) ?? scenes[0]);
  const paint = () => placeLabels(view, draw(renderer, meshes, textures, view), element("labels"), canvas);
  const get = () => view;
  const set = (/** @type {View} */ next) => {
    const panelChanged = next.scene !== view.scene || next.hidden !== view.hidden;
    view = next;
    if (panelChanged) showPanel(view, set);
    window.requestAnimationFrame(paint);
  };
  bindPointer(canvas, get, set);
  bindKeys(canvas, get, set);
  bindReadout(canvas, get, cells, plan.blocks);
  bindControls(scenes, get, set);
  new ResizeObserver(() => window.requestAnimationFrame(paint)).observe(canvas);
  showPanel(view, set);
  paint();
  element("status").hidden = true;
  document.documentElement.dataset.ready = "true";
}

try {
  await main();
} catch (error) {
  const status = element("status");
  status.hidden = false;
  status.textContent = `The 3D view could not start: ${error instanceof Error ? error.message : String(error)}`;
}
