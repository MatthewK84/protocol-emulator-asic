/** The frame guard player: two recorded orders, stepped clock by clock. */

import { button, byId, make, timeOf } from "./dom.js";
import { drawWires, wireNames } from "./waves.js";

/** @typedef {import("./waves.js").Wire} Wire */
/** @typedef {{name: string, bits: number}} Field */
/** @typedef {{name: string, quantity: number, price: number, clocks: number, first_edge: number, wires: Wire[]}} Order */
/** @typedef {{pin_to_pin_clocks: number, bit_clocks: number, fields: Field[], orders: Order[]}} Guard */
/** @typedef {{name: string, from: number, to: number}} Placed */

const WIDTH = 1040;
const TAIL = 24;
const FRAME_MS = 40;

/** What lane 1 does with each field. */
const LANE1 = {
  Preamble: "Finds the start of the order.",
  Start: "Checks the start byte and lines up with it.",
  Type: "Checks that this is an order.",
  Id: "Remembers the id, so it can report it to the host.",
  Quantity: "Compares each bit with the limit of 100 as it arrives.",
  Price: "Compares each bit with both limits, 9,500 and 10,500, as it arrives.",
};

/** Where each field sits on the input wire. @param {Guard} guard @param {Order} order @returns {Placed[]} */
export function placeFields(guard, order) {
  let at = order.first_edge;
  return guard.fields.map((field) => {
    const from = at;
    at += field.bits * guard.bit_clocks;
    return { name: field.name, from, to: at };
  });
}

/** @param {Order} order @param {Placed} field @returns {{lane0: string, lane1: string}} */
export function story(order, field) {
  const passed = order.name === "passed";
  if (field.name === "CRC") {
    return passed
      ? { lane0: "Copies the check code.", lane1: "The price is allowed. Compares the check code." }
      : { lane0: "Sees the stop signal and lets go. The rest of the order never leaves.",
          lane1: "The price is one too high. Raises the stop signal inside the chip." };
  }
  if (field.name === "End") {
    return passed
      ? { lane0: "Has permission, so it sends the end mark. The exchange accepts the order.", lane1: "Gives permission." }
      : { lane0: "Sends nothing. Without the end mark, the exchange throws the order away.", lane1: "Reports the id and the reason to the host." };
  }
  return { lane0: "Copies each bit to the output, one bit behind.", lane1: LANE1[/** @type {keyof typeof LANE1} */ (field.name)] };
}

/** @param {Placed[]} fields @param {number} clock @returns {number} */
function fieldAt(fields, clock) {
  const found = fields.findIndex((field) => clock < field.to);
  return found === -1 ? fields.length - 1 : found;
}

class Player {
  /** @param {Guard} guard */
  constructor(guard) {
    this.guard = guard;
    this.order = guard.orders[0];
    this.fields = placeFields(guard, this.order);
    this.clock = 0;
    this.timer = 0;
    this.end = this.fields[this.fields.length - 1].to + TAIL;
    this.slider = /** @type {HTMLInputElement} */ (byId("guard-slider"));
    this.slider.max = String(this.end);
    this.slider.addEventListener("input", () => {
      this.pause();
      this.moveTo(Number(this.slider.value));
    });
    this.playButton = button("Play", () => (this.timer === 0 ? this.play() : this.pause()));
    this.playButton.className = "primary";
    byId("guard-controls").prepend(
      this.playButton,
      button("Back", () => this.step(-1)),
      button("Next field", () => this.step(1)),
    );
    this.choices = guard.orders.map((order) => {
      const text = `Price ${order.price.toLocaleString("en-US")}`;
      return button(text, () => this.choose(order));
    });
    byId("guard-orders").append(...this.choices);
  }

  /** @param {Order} order */
  choose(order) {
    this.order = order;
    this.fields = placeFields(this.guard, order);
    this.choices.forEach((node, i) => node.setAttribute("aria-pressed", String(this.guard.orders[i] === order)));
    this.draw();
    this.moveTo(0);
    this.play();
  }

  draw() {
    const span = { from: 0, to: this.end };
    const names = make("div", "band", this.fields.map((field) => {
      const node = make("span", "", [field.name]);
      node.style.left = `${field.from / this.end * 100}%`;
      node.style.width = `${(field.to - field.from) / this.end * 100}%`;
      return node;
    }));
    this.cover = make("div", "cover");
    const paper = make("div", "paper", [names, drawWires(this.order.wires, span, WIDTH), this.cover]);
    paper.style.width = `${WIDTH}px`;
    this.bands = [...names.children];
    this.scroller = make("div", "scroll", [paper]);
    byId("guard-wave").replaceChildren(wireNames(this.order.wires), this.scroller);
  }

  /** @param {number} direction */
  step(direction) {
    this.pause();
    const stops = [0, ...this.fields.map((field) => field.to - 1), this.end];
    const next = direction > 0
      ? stops.find((stop) => stop > this.clock)
      : stops.filter((stop) => stop < this.clock).pop();
    if (next !== undefined) this.moveTo(next);
  }

  /** @param {number} clock */
  moveTo(clock) {
    this.clock = Math.min(clock, this.end);
    this.slider.value = String(this.clock);
    const x = this.clock / this.end * WIDTH;
    if (this.cover) this.cover.style.left = `${x}px`;
    if (this.scroller) this.scroller.scrollLeft = x - this.scroller.clientWidth * 0.7;
    const now = fieldAt(this.fields, this.clock);
    this.bands?.forEach((node, i) => node.classList.toggle("now", i === now));
    this.tell(this.fields[now]);
  }

  /** @param {Placed} field */
  tell(field) {
    const words = story(this.order, field);
    byId("guard-clock").textContent = `Clock ${this.clock}, ${timeOf(this.clock)}`;
    byId("guard-lane0").textContent = words.lane0;
    byId("guard-lane1").textContent = words.lane1;
    const done = this.clock >= this.end;
    const passed = this.order.name === "passed";
    const verdict = byId("guard-verdict");
    verdict.textContent = done ? (passed ? "Passed" : "Blocked") : "In progress";
    verdict.className = done ? (passed ? "verdict good" : "verdict bad") : "verdict";
  }

  play() {
    this.pause();
    if (this.clock >= this.end) this.moveTo(0);
    this.playButton.textContent = "Pause";
    this.timer = window.setInterval(() => {
      this.moveTo(this.clock + 2);
      if (this.clock >= this.end) this.pause();
    }, FRAME_MS);
  }

  pause() {
    window.clearInterval(this.timer);
    this.timer = 0;
    this.playButton.textContent = "Play";
  }
}

/** @param {Guard} guard */
export function showGuard(guard) {
  const player = new Player(guard);
  player.choose(guard.orders[1]);
  player.pause();
  player.moveTo(player.end);
}
