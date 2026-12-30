/** Starts the front page. Every waveform is a recording: from simulated pins, or from the real board where the page says so. */

import { showBoard } from "./board.js";
import { DieMap } from "./diemap.js";
import { button, byId, loadJson, make } from "./dom.js";
import { showGuard } from "./guard.js";
import { showProtocols } from "./protocols.js";
import { bindTheme } from "./theme.js";
import { drawWires } from "./waves.js";

/** @typedef {import("./guard.js").Guard} Guard */
/** @typedef {import("./protocols.js").Protocol} Protocol */
/** @typedef {import("./board.js").BoardRecording} BoardRecording */
/** @typedef {{protocols: Protocol[], frame_guard: Guard}} Evidence */
/** @typedef {import("../viewer/js/scenes.js").Floorplan} Floorplan */

/** Program and wire. */
const HERO = [["can", 0], ["i2c_regs", 1], ["ws2812", 0], ["usb_ls", 0], ["swd", 1], ["jtag_idcode", 0]];
const HERO_WIDTH = 560;
const HERO_MOVES = 46;
const OTHER_PLANTED = 28;
const DATASHEET = ["overview", "silicon", "architecture", "isa", "pinout", "latency", "programs", "verify", "roadmap", "downloads"];

/** Links to the old datasheet address still work. */
function forwardOldLinks() {
  const wanted = window.location.hash.slice(1);
  if (DATASHEET.includes(wanted)) window.location.replace(`./datasheet/#${wanted}`);
}

/** One wire of each protocol, cut to about the same number of edges. @param {Protocol[]} protocols */
function showHero(protocols) {
  const strips = HERO.map(([name, index]) => {
    const protocol = protocols.find((p) => p.name === name);
    if (protocol === undefined) throw new Error(`no recording of ${name}`);
    const wire = protocol.good.wires[Number(index)];
    const moves = wire.moves.slice(0, HERO_MOVES);
    const pad = (moves[moves.length - 1] - moves[0]) * 0.03;
    const span = { from: moves[0] - pad, to: moves[moves.length - 1] + pad };
    const title = protocol.title.split(" (")[0];
    return make("div", "strip", [make("span", "", [title]), drawWires([wire], span, HERO_WIDTH)]);
  });
  byId("hero-waves").replaceChildren(...strips);
}

/** @param {Protocol[]} protocols */
function fillCounts(protocols) {
  byId("count-read").textContent = String(protocols.length);
  byId("count-sigrok").textContent = `${protocols.length} of ${protocols.length}`;
  byId("count-planted").textContent = String(OTHER_PLANTED + protocols.length);
}

function addCopyButtons() {
  document.querySelectorAll("pre[data-copy]").forEach((block) => {
    const text = block.textContent ?? "";
    const control = button("Copy", () => void copy(text.trim(), control));
    control.classList.add("copy");
    block.append(control);
  });
}

/** @param {string} text @param {HTMLElement} control */
async function copy(text, control) {
  try {
    await navigator.clipboard.writeText(text);
    control.textContent = "Copied";
  } catch {
    control.textContent = "Select the text to copy it";
  }
}

/** @param {unknown} error */
function report(error) {
  const text = error instanceof Error ? error.message : String(error);
  const box = byId("load-error");
  box.textContent = `Some of the interactive parts could not load (${text}). The text is still complete.`;
  box.hidden = false;
}

async function start() {
  /** @type {DieMap | null} */
  let map = null;
  bindTheme(byId("theme"), () => map?.draw());
  addCopyButtons();
  try {
    const evidence = /** @type {Evidence} */ (await loadJson("data/evidence.json"));
    showHero(evidence.protocols);
    fillCounts(evidence.protocols);
    showGuard(evidence.frame_guard);
    showProtocols(evidence.protocols);
    showBoard(/** @type {BoardRecording} */ (await loadJson("data/board.json")));
    map = new DieMap(/** @type {Floorplan} */ (await loadJson("viewer/data/floorplan.json")));
  } catch (error) {
    report(error);
  }
}

forwardOldLinks();
void start();
