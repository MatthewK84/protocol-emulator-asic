/** The recording from the real board: our I2C program and the audio chip on one bus. */

import { button, byId, make, timeOf } from "./dom.js";
import { drawReadings, drawWires, readableWidth, wireNames } from "./waves.js";

/** @typedef {import("./waves.js").Recording & {expect: string[]}} BoardRecording */

const TALKS = ["Resets it", "Reads 97 00", "Writes 1F", "Reads 1F 00"];
const FIRST_SHOWN = 1;
const LEAD_PX = 24;
const MARGIN = 12;

/** @param {BoardRecording} recording */
export function showBoard(recording) {
  const scroller = make("div", "scroll");
  byId("board-wave").replaceChildren(wireNames(recording.wires), scroller);
  const last = Math.max(...recording.sigrok.map((reading) => reading.to));
  const span = { from: 0, to: last * 1.02 };
  const width = readableWidth(recording, scroller.clientWidth - MARGIN);
  const wrong = (/** @type {number} */ i) => recording.sigrok[i].text !== recording.expect[i];
  const paper = make("div", "paper", [
    drawWires(recording.wires, span, width),
    drawReadings(recording.sigrok, span, width, wrong),
  ]);
  paper.style.width = `${width}px`;
  scroller.append(paper);

  const starts = recording.sigrok.filter((reading) => reading.text === "Start").map((reading) => reading.from);
  if (starts.length !== TALKS.length) throw new Error("the board recording has another number of conversations");
  const place = (/** @type {number} */ i) => Math.max(0, starts[i] / span.to * width - LEAD_PX);
  const jumps = TALKS.map((name, i) => button(name, () => choose(i)));
  /** @param {number} chosen */
  const choose = (chosen) => {
    jumps.forEach((node, i) => node.setAttribute("aria-pressed", String(i === chosen)));
    scroller.scrollLeft = place(chosen);
  };
  byId("board-jumps").replaceChildren(...jumps);
  byId("board-time").textContent = timeOf(recording.clocks);
  choose(FIRST_SHOWN);
}
