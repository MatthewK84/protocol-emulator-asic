/** The three views: what is drawn, how it is named, and where the camera starts. */

/** @typedef {import("./math.js").Vec3} Vec3 */
/** @typedef {import("./camera.js").Camera} Camera */
/** @typedef {{key: string, name: string, detail: string, token: string, kind: "boxes" | "sheet", level: number,
 *   strength: number, at: Vec3, count: number, instances?: Float32Array, texture?: string, labeled: boolean}} Part */
/** @typedef {{key: string, title: string, note: string, size: [number, number], spread: {start: number, max: number} | null,
 *   camera: Camera, parts: Part[], pick: boolean}} Scene */
/** @typedef {{die_um: [number, number], blocks: {key: string, name: string, cells: number, area_um2: number}[],
 *   masters: {name: string, w: number, h: number}[], cells_x100_y100_master_block: number[]}} Floorplan */
/** @typedef {{origin_um: [number, number], size_um: [number, number], boxes_nm: Record<string, number[][]>}} Closeup */
/** @typedef {{x: number, y: number, w: number, h: number, master: string, block: number}} Cell */

const CELL_HEIGHT = 7;
const SRAM_HEIGHT = 12;
/** Anything wider than this, in um, is a memory. */
const MACRO_WIDTH = 100;
const GRID_LINE = 1.6;
const LABEL_BIN = 130;

/** Bottom and thickness of each close-up layer, in um. Drawn for clarity, not to process scale. */
const CLOSEUP_LEVELS = {
  nwell: [0, 0.12], active: [0.12, 0.25], poly: [0.5, 0.3], contact: [0.8, 0.5],
  metal1: [1.3, 0.45], via1: [1.75, 0.5], metal2: [2.25, 0.45], via2: [2.7, 0.5],
  metal3: [3.2, 0.45], via3: [3.65, 0.5], metal4: [4.15, 0.6],
};

const LAYER_NAMES = {
  nwell: "N-well", active: "Active", poly: "Gate poly", contact: "Contacts",
  metal1: "Metal 1", via1: "Via 1", metal2: "Metal 2", via2: "Via 2",
  metal3: "Metal 3", via3: "Via 3", metal4: "Metal 4",
};

const SHEET_LAYERS = [
  { key: "active", detail: "transistor areas", strength: 0.4 },
  { key: "poly", detail: "transistor gates", strength: 0.35 },
  { key: "metal1", detail: "wiring inside cells", strength: 0.4 },
  { key: "metal2", detail: "vertical signal wires", strength: 1.5 },
  { key: "metal3", detail: "horizontal signal wires", strength: 1.7 },
  { key: "metal4", detail: "power stripes, long wires", strength: 1.2 },
];

/** @param {Floorplan} plan @returns {Cell[]} */
export function cellsOf(plan) {
  const raw = plan.cells_x100_y100_master_block;
  return Array.from({ length: raw.length / 4 }, (_, i) => {
    const master = plan.masters[raw[i * 4 + 2]];
    return {
      x: raw[i * 4] / 100, y: raw[i * 4 + 1] / 100, w: master.w, h: master.h,
      master: master.name, block: raw[i * 4 + 3],
    };
  });
}

/** @param {Part} part fields that differ from the defaults @returns {Part} */
const part = (fields) => ({
  detail: "", kind: "boxes", level: 0, strength: 1, at: [0, 0, 0], count: 0, labeled: true, ...fields,
});

/** Middle of the cells in the busiest square of the die, so a label sits on its block. @param {Cell[]} cells @returns {[number, number]} */
function busiest(cells) {
  /** @type {Map<string, Cell[]>} */
  const bins = new Map();
  cells.forEach((c) => {
    const key = `${Math.floor((c.x + c.w / 2) / LABEL_BIN)},${Math.floor((c.y + c.h / 2) / LABEL_BIN)}`;
    bins.set(key, [...(bins.get(key) ?? []), c]);
  });
  const areaOf = (/** @type {Cell[]} */ list) => list.reduce((sum, c) => sum + c.w * c.h, 0);
  const best = [...bins.values()].reduce((a, b) => (areaOf(b) > areaOf(a) ? b : a), []);
  const total = areaOf(best) || 1;
  return [
    best.reduce((sum, c) => sum + (c.x + c.w / 2) * c.w * c.h, 0) / total,
    best.reduce((sum, c) => sum + (c.y + c.h / 2) * c.w * c.h, 0) / total,
  ];
}

/** @param {Floorplan} plan @returns {Part[]} the die slab and its 8 x 4 tile lines */
function dieParts(plan) {
  const [w, h] = plan.die_um;
  const vertical = Array.from({ length: 9 }, (_, i) => [w * i / 8 - GRID_LINE / 2, 0, -0.5, GRID_LINE, h, 0.8]);
  const horizontal = Array.from({ length: 5 }, (_, i) => [0, h * i / 4 - GRID_LINE / 2, -0.5, w, GRID_LINE, 0.8]);
  return [
    part({ key: "die", name: "Die", token: "--die-base", labeled: false, instances: new Float32Array([0, 0, -14, w, h, 13.4]), count: 1 }),
    part({ key: "grid", name: "8 x 4 tiles", token: "--die-grid", labeled: false, instances: new Float32Array([...vertical, ...horizontal].flat()), count: 14 }),
  ];
}

/** @param {Floorplan} plan @param {Cell[]} cells @returns {Part[]} one part for each design block */
function blockParts(plan, cells) {
  return plan.blocks.map((block, index) => {
    const mine = cells.filter((cell) => cell.block === index);
    const heightOf = (/** @type {Cell} */ cell) => (cell.w > MACRO_WIDTH ? SRAM_HEIGHT : CELL_HEIGHT);
    const height = Math.max(...mine.map(heightOf));
    const memories = mine.filter((c) => c.w > MACRO_WIDTH);
    const flat = mine.flatMap((c) => [c.x, c.y, 0, c.w, c.h, heightOf(c)]);
    return part({
      key: block.key, name: block.name, token: `--block-${block.key}`, labeled: block.key !== "other",
      detail: `${Math.round(block.area_um2).toLocaleString("en-US")} µm²`,
      at: [...busiest(memories.length > 0 ? memories : mine), height],
      count: mine.length, instances: new Float32Array(flat),
    });
  });
}

/** @param {Floorplan} plan @param {Cell[]} cells @returns {Scene} */
export function blocksScene(plan, cells) {
  const [w, h] = plan.die_um;
  return {
    key: "blocks", title: "Blocks", size: plan.die_um, spread: null, pick: true,
    note: "Every placed cell, colored by the registers it feeds. Fill cells are left out. Cell height is drawn for clarity.",
    camera: { yaw: -20, pitch: 46, distance: 2950, target: [w * 0.49, h * 0.45, 0] },
    parts: [...dieParts(plan), ...blockParts(plan, cells)],
  };
}

/** @param {Floorplan} plan @param {Cell[]} cells @returns {Scene} */
export function layersScene(plan, cells) {
  const [w, h] = plan.die_um;
  const blocks = blockParts(plan, cells).map((p) => ({ ...p, labeled: false }));
  const sheets = SHEET_LAYERS.map((layer, i) => part({
    key: layer.key, name: LAYER_NAMES[layer.key], detail: layer.detail, token: `--layer-${layer.key}`,
    kind: "sheet", level: i + 1, strength: layer.strength, texture: layer.key, at: [0, 0, 0], count: 1,
  }));
  return {
    key: "layers", title: "Layers", size: plan.die_um, spread: { start: 105, max: 260 }, pick: false,
    note: "The six drawn layers of the finished layout over the placed cells. Spacing is drawn for clarity.",
    camera: { yaw: -28, pitch: 27, distance: 3500, target: [w * 0.46, h * 0.5, 330] },
    parts: [...dieParts(plan), ...blocks, ...sheets],
  };
}

/** @param {Closeup} closeup @returns {Scene} */
export function closeupScene(closeup) {
  const [w, h] = closeup.size_um;
  const parts = Object.entries(closeup.boxes_nm).map(([key, boxes], i) => {
    const [bottom, thickness] = CLOSEUP_LEVELS[key];
    const flat = boxes.flatMap(([x, y, bw, bh]) => [x / 1000, y / 1000, bottom, bw / 1000, bh / 1000, thickness]);
    return part({
      key, name: LAYER_NAMES[key], token: `--layer-${key}`, level: i, labeled: false,
      detail: `${boxes.length.toLocaleString("en-US")} boxes`, count: boxes.length, instances: new Float32Array(flat),
    });
  });
  const slab = part({ key: "die", name: "Silicon", token: "--die-base", labeled: false, count: 1,
    instances: new Float32Array([0, 0, -1.2, w, h, 1.2]) });
  return {
    key: "closeup", title: "Close-up", size: closeup.size_um, spread: { start: 0, max: 2 }, pick: false,
    note: `The real polygons of a ${w} x ${h} µm window at (${closeup.origin_um.join(", ")}) µm. Layer heights are drawn for clarity.`,
    camera: { yaw: -32, pitch: 40, distance: 72, target: [w * 0.5, h * 0.46, 1.5] },
    parts: [slab, ...parts],
  };
}
