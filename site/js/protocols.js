/** The protocol table, and the recording of the chosen one with what sigrok read from it. */

import { button, byId, link, make, timeOf } from "./dom.js";
import { PROTOCOLS, SOURCE } from "./facts.js";
import { drawReadings, drawWires, wireNames } from "./waves.js";

/** @typedef {import("./waves.js").Wire} Wire */
/** @typedef {import("./waves.js").Reading} Reading */
/** @typedef {{clocks: number, wires: Wire[], sigrok: Reading[]}} Recording */
/** @typedef {{name: string, title: string, decoder: string, expect: string[], mistake: {line: string, becomes: string},
 *   good: Recording, bad: Recording}} Protocol */

const MAX_WIDTH = 24_000;
const PULSE_PX = 9;
const MARGIN = 12;

/** @param {boolean} yes @param {string} text @returns {HTMLElement} */
const mark = (yes, text) => make("span", yes ? "mark yes" : "mark no", [text]);

/** @param {Recording} recording @param {Protocol} protocol @returns {boolean} */
const matches = (recording, protocol) =>
  recording.sigrok.map((r) => r.text).join("|") === protocol.expect.join("|");

/** The four SPI modes share one row. @param {Protocol[]} protocols @returns {Protocol[][]} */
function groups(protocols) {
  const modes = protocols.filter((p) => p.name.startsWith("spi_mode"));
  return protocols.filter((p) => !modes.slice(1).includes(p)).map((p) => (p === modes[0] ? modes : [p]));
}

/** @param {Protocol[]} group @param {() => void} open @returns {HTMLElement} */
function row(group, open) {
  const facts = PROTOCOLS[group[0].name];
  const readBack = group.every((protocol) => matches(protocol.good, protocol));
  const refused = group.every((protocol) => !matches(protocol.bad, protocol));
  const name = button(titleOf(group), open);
  return make("tr", "", [
    make("th", "", [name]),
    make("td", "", [facts.rate]),
    make("td", "", [mark(readBack, readBack ? "Read back" : "Wrong")]),
    make("td", "", [mark(refused, refused ? "Refused" : "Missed")]),
    make("td", "", [mark(facts.netlist, facts.netlist ? "Passed" : "Not yet")]),
    make("td", "", [mark(false, "Not yet")]),
  ]);
}

/** @param {Protocol[]} group @returns {string} */
const titleOf = (group) => (group.length === 1 ? group[0].title : "SPI controller, modes 0 to 3");

/** Wide enough that a typical pulse can be seen. @param {Recording} recording @param {number} room @returns {number} */
function readableWidth(recording, room) {
  const gaps = recording.wires.flatMap((wire) => wire.moves.slice(1).map((clock, i) => clock - wire.moves[i]));
  const sorted = gaps.sort((a, b) => a - b);
  const typical = sorted[Math.floor(sorted.length / 4)] ?? recording.clocks;
  return Math.min(MAX_WIDTH, Math.max(room, recording.clocks / typical * PULSE_PX));
}

class Panel {
  /** @param {Protocol[]} group @param {HTMLElement} box */
  constructor(group, box) {
    this.group = group;
    this.box = box;
    this.protocol = group[0];
    this.faulty = false;
    this.width = 0;
    this.scroller = make("div", "scroll");
  }

  /** @param {boolean} faulty */
  show(faulty) {
    this.faulty = faulty;
    this.width = 0;
    this.draw();
  }

  /** @param {number} factor */
  zoom(factor) {
    const place = this.scroller.scrollLeft / this.width;
    this.width = Math.min(MAX_WIDTH, this.width * factor);
    this.draw();
    this.scroller.scrollLeft = place * this.width;
  }

  draw() {
    const { protocol } = this;
    const recording = this.faulty ? protocol.bad : protocol.good;
    const facts = PROTOCOLS[protocol.name];
    const opening = this.width === 0;
    this.scroller = make("div", "scroll");
    const wave = make("div", "wave", [wireNames(recording.wires), this.scroller]);
    this.box.replaceChildren(
      make("div", "recording-head", [
        make("div", "", [make("h3", "", [protocol.title]), make("p", "", [facts.note])]),
        this.switches(),
      ]),
      wave,
      this.caption(recording),
    );
    const last = Math.max(...recording.wires.flatMap((wire) => wire.moves), ...recording.sigrok.map((r) => r.to));
    const span = { from: 0, to: Math.min(recording.clocks, last * 1.02) };
    const room = this.scroller.clientWidth - MARGIN;
    this.width = opening ? readableWidth(recording, room) : Math.max(room, this.width);
    const wrong = (/** @type {number} */ i) => this.faulty && recording.sigrok[i].text !== protocol.expect[i];
    const paper = make("div", "paper", [
      drawWires(recording.wires, span, this.width),
      drawReadings(recording.sigrok, span, this.width, wrong),
    ]);
    paper.style.width = `${this.width}px`;
    this.scroller.append(paper);
    if (opening) this.scroller.scrollLeft = (facts.start ?? 0) / span.to * this.width;
  }

  /** @returns {HTMLElement} */
  switches() {
    const good = button("As written", () => this.show(false));
    const bad = button("With one mistake", () => this.show(true));
    good.setAttribute("aria-pressed", String(!this.faulty));
    bad.setAttribute("aria-pressed", String(this.faulty));
    const modes = this.group.length === 1 ? [] : this.group.map((protocol, i) => {
      const node = button(`Mode ${i}`, () => {
        this.protocol = protocol;
        this.show(this.faulty);
      });
      node.setAttribute("aria-pressed", String(protocol === this.protocol));
      return node;
    });
    return make("div", "controls", [...modes, good, bad, button("Zoom in", () => this.zoom(2)), button("Zoom out", () => this.zoom(0.5))]);
  }

  /** @param {Recording} recording @returns {HTMLElement} */
  caption(recording) {
    const { mistake, name, decoder } = this.protocol;
    const wrong = recording.sigrok.length === 0 ? "sigrok then reads nothing. " : "Red boxes are what sigrok then read wrong. ";
    const how = this.faulty
      ? [`The line `, make("code", "", [mistake.line]), " became ", make("code", "", [mistake.becomes]), `. ${wrong}`]
      : [`The boxes are what sigrok's ${decoder} decoder read from the pins. `];
    return make("p", "small", [
      `Recorded for ${timeOf(recording.clocks)}. `, ...how, link("Program source", `${SOURCE}/programs/${name}.s`), ".",
    ]);
  }
}

/** The recording opens under its row. @param {Protocol[]} protocols */
export function showProtocols(protocols) {
  const listed = groups(protocols);
  const box = make("div", "panel recording");
  const cell = make("td", "", [box]);
  cell.setAttribute("colspan", "6");
  const drawer = make("tr", "drawer", [cell]);
  const rows = listed.map((group, i) => row(group, () => choose(i)));
  /** @param {number} index */
  const choose = (index) => {
    rows.forEach((node, i) => {
      node.classList.toggle("chosen", i === index);
      node.querySelector("button")?.setAttribute("aria-expanded", String(i === index));
    });
    rows[index].after(drawer);
    new Panel(listed[index], box).draw();
  };
  byId("protocol-rows").append(...rows);
  choose(listed.findIndex((group) => group[0].name === "i2c_regs"));
}
