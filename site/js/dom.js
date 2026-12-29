/** Small helpers for building the page. */

/** @param {string} id @returns {HTMLElement} */
export function byId(id) {
  const found = document.getElementById(id);
  if (found === null) throw new Error(`the page has no #${id}`);
  return found;
}

/** @param {string} tag @param {string} className @param {(Node | string)[]} children @returns {HTMLElement} */
export function make(tag, className = "", children = []) {
  const node = document.createElement(tag);
  if (className !== "") node.className = className;
  node.append(...children);
  return node;
}

/** @param {string} text @param {string} href @returns {HTMLElement} */
export function link(text, href) {
  const node = make("a", "", [text]);
  node.setAttribute("href", href);
  return node;
}

/** @param {string} text @param {() => void} press @returns {HTMLElement} */
export function button(text, press) {
  const node = make("button", "", [text]);
  node.setAttribute("type", "button");
  node.addEventListener("click", press);
  return node;
}

/** @param {string} url @returns {Promise<unknown>} */
export async function loadJson(url) {
  const reply = await fetch(url);
  if (!reply.ok) throw new Error(`${url} gave ${reply.status}`);
  return reply.json();
}

/** Clocks at 60 MHz as a time people can read. @param {number} clocks @returns {string} */
export function timeOf(clocks) {
  const ns = clocks * 1000 / 60;
  if (ns < 1000) return `${ns.toFixed(0)} ns`;
  if (ns < 1_000_000) return `${(ns / 1000).toFixed(ns < 100_000 ? 1 : 0)} µs`;
  return `${(ns / 1_000_000).toFixed(1)} ms`;
}
