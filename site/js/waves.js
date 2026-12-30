/** Draws recorded wires: levels as lines, and what a decoder read as boxes under them. */

import { make } from "./dom.js";

/** @typedef {{name: string, first: number, moves: number[]}} Wire */
/** @typedef {{from: number, to: number, text: string}} Reading */
/** @typedef {{clocks: number, wires: Wire[], sigrok: Reading[]}} Recording */
/** @typedef {{from: number, to: number}} Span */

const SVG = "http://www.w3.org/2000/svg";
const ROW = 40;
const SWING = 22;
const READING_HEIGHT = 24;
const MIN_READING = 14;
const PULSE_PX = 9;
export const MAX_WIDTH = 24_000;

/** Time to x position. @param {Span} span @param {number} width */
const scale = (span, width) => (/** @type {number} */ clock) => (clock - span.from) / (span.to - span.from) * width;

/** @param {Wire} wire @param {Span} span @param {number} width @param {number} top @returns {string} an SVG path */
export function wirePath(wire, span, width, top) {
  const x = scale(span, width);
  const y = (/** @type {number} */ level) => top + (level === 1 ? 0 : SWING);
  const before = wire.moves.filter((clock) => clock <= span.from).length;
  const inside = wire.moves.slice(before).filter((clock) => clock < span.to);
  const start = (wire.first + before) % 2;
  const steps = inside.map((clock, i) => `H${x(clock).toFixed(1)}V${y((start + i + 1) % 2)}`);
  return `M0 ${y(start)}${steps.join("")}H${width}`;
}

/** @param {Wire[]} wires @param {Span} span @param {number} width @returns {SVGSVGElement} */
export function drawWires(wires, span, width) {
  const svg = document.createElementNS(SVG, "svg");
  const height = wires.length * ROW;
  svg.setAttribute("width", String(width));
  svg.setAttribute("height", String(height));
  svg.setAttribute("aria-hidden", "true");
  wires.forEach((wire, row) => {
    const path = document.createElementNS(SVG, "path");
    path.setAttribute("d", wirePath(wire, span, width, row * ROW + (ROW - SWING) / 2));
    path.setAttribute("class", `wire wire-${row}`);
    svg.append(path);
  });
  return svg;
}

/** Wide enough that a typical pulse can be seen. @param {Recording} recording @param {number} room @returns {number} */
export function readableWidth(recording, room) {
  const gaps = recording.wires.flatMap((wire) => wire.moves.slice(1).map((clock, i) => clock - wire.moves[i]));
  const sorted = gaps.sort((a, b) => a - b);
  const typical = sorted[Math.floor(sorted.length / 4)] ?? recording.clocks;
  return Math.min(MAX_WIDTH, Math.max(room, recording.clocks / typical * PULSE_PX));
}

/** @param {Wire[]} wires @returns {HTMLElement} the names, one row for each wire */
export function wireNames(wires) {
  return make("div", "wire-names", wires.map((wire) => make("span", "", [wire.name])));
}

/** Rows so that readings at the same time do not cover each other. @param {Reading[]} readings @returns {number[]} */
export function rowsFor(readings) {
  /** @type {number[]} */
  const ends = [];
  return readings.map((reading) => {
    const free = ends.findIndex((end) => end <= reading.from);
    const row = free === -1 ? ends.length : free;
    ends[row] = Math.max(reading.to, reading.from + 1);
    return row;
  });
}

/** @param {Reading[]} readings @param {Span} span @param {number} width @param {(i: number) => boolean} isWrong
 *  @returns {HTMLElement} */
export function drawReadings(readings, span, width, isWrong) {
  const x = scale(span, width);
  const rows = rowsFor(readings);
  const boxes = readings.map((reading, i) => {
    const box = make("span", isWrong(i) ? "reading wrong" : "reading", [reading.text]);
    box.title = reading.text;
    box.style.left = `${x(reading.from)}px`;
    box.style.width = `${Math.max(MIN_READING, x(reading.to) - x(reading.from) - 2)}px`;
    box.style.top = `${rows[i] * READING_HEIGHT}px`;
    return box;
  });
  const holder = make("div", "readings", boxes);
  holder.style.height = `${(Math.max(0, ...rows) + 1) * READING_HEIGHT}px`;
  holder.style.width = `${width}px`;
  return holder;
}
