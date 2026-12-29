/** The clickable map of the die: every placed cell, colored by the block it belongs to. */

import { byId, button, link, make } from "./dom.js";
import { cellsOf } from "../viewer/js/scenes.js";
import { BLOCKS, SOURCE } from "./facts.js";

/** @typedef {import("../viewer/js/scenes.js").Floorplan} Floorplan */
/** @typedef {import("../viewer/js/scenes.js").Cell} Cell */

const FADED = 0.16;
const NEAR_UM = 12;

/** @param {string} token @returns {string} */
const color = (token) => getComputedStyle(document.documentElement).getPropertyValue(token).trim();

export class DieMap {
  /** @param {Floorplan} plan */
  constructor(plan) {
    this.plan = plan;
    this.cells = cellsOf(plan);
    this.canvas = /** @type {HTMLCanvasElement} */ (byId("die"));
    this.chosen = plan.blocks.findIndex((block) => block.key === "lane0");
    this.buttons = plan.blocks.map((block, i) => {
      const swatch = make("i", `swatch block-${block.key}`);
      const node = button("", () => this.choose(i));
      node.append(swatch, block.name);
      return node;
    });
    byId("die-blocks").append(...this.buttons);
    this.canvas.addEventListener("click", (event) => this.press(event));
    new ResizeObserver(() => this.draw()).observe(this.canvas);
    this.choose(this.chosen);
  }

  /** @param {MouseEvent} event */
  press(event) {
    const box = this.canvas.getBoundingClientRect();
    const x = (event.clientX - box.left) / box.width * this.plan.die_um[0];
    const y = (1 - (event.clientY - box.top) / box.height) * this.plan.die_um[1];
    const away = (/** @type {Cell} */ c) => Math.hypot(
      Math.max(c.x - x, 0, x - c.x - c.w), Math.max(c.y - y, 0, y - c.y - c.h));
    const nearest = this.cells.reduce((best, c) => (away(c) < away(best) ? c : best));
    if (away(nearest) <= NEAR_UM) this.choose(nearest.block);
  }

  /** @param {number} index */
  choose(index) {
    this.chosen = index;
    this.buttons.forEach((node, i) => node.setAttribute("aria-pressed", String(i === index)));
    this.draw();
    this.describe();
  }

  draw() {
    const ratio = window.devicePixelRatio || 1;
    const width = this.canvas.clientWidth * ratio;
    const [dieWidth, dieHeight] = this.plan.die_um;
    const k = width / dieWidth;
    this.canvas.width = width;
    this.canvas.height = dieHeight * k;
    const paint = this.canvas.getContext("2d");
    if (paint === null) return;
    paint.fillStyle = color("--die-base");
    paint.fillRect(0, 0, this.canvas.width, this.canvas.height);
    this.plan.blocks.forEach((block, i) => {
      paint.fillStyle = color(`--block-${block.key}`);
      paint.globalAlpha = i === this.chosen ? 1 : FADED;
      this.cells.filter((c) => c.block === i).forEach((c) => {
        paint.fillRect(c.x * k, (dieHeight - c.y - c.h) * k, Math.max(1, c.w * k - 0.4), Math.max(1, c.h * k - 0.4));
      });
    });
  }

  describe() {
    const block = this.plan.blocks[this.chosen];
    const facts = BLOCKS[block.key];
    const size = `${block.cells.toLocaleString("en-US")} cells, ${Math.round(block.area_um2).toLocaleString("en-US")} µm²`;
    const files = facts.files.flatMap((name) => [link(name, `${SOURCE}/src/${name}`), " "]);
    byId("die-detail").replaceChildren(
      make("div", "", [
        make("h3", "", [make("i", `swatch block-${block.key}`), block.name]),
        make("p", "small", [size]),
        ...facts.about.map((text) => make("p", "", [text])),
        make("p", "files", files),
      ]),
      make("div", "", [
        make("h3", "", ["What checks it"]),
        make("ul", "", facts.checks.map((text) => make("li", "", [text]))),
      ]),
    );
  }
}
