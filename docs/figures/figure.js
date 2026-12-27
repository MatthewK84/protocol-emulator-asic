/** Shared helpers for the documentation figures. */

/** @param {string} path @returns {Promise<any>} */
export async function loadJson(path) {
  const response = await fetch(path);
  if (!response.ok) throw new Error(`${path}: ${response.status}`);
  return response.json();
}

/** @param {number} value @param {number} [digits] @returns {string} */
export const format = (value, digits = 0) => value.toLocaleString("en-US", { minimumFractionDigits: digits, maximumFractionDigits: digits });

/** @param {string} token @returns {string} the colour behind a CSS token */
export const token = (name) => getComputedStyle(document.documentElement).getPropertyValue(name).trim();

/** @param {string} id @returns {HTMLElement} */
export function byId(id) {
  const found = document.getElementById(id);
  if (found === null) throw new Error(`missing #${id}`);
  return found;
}

/** @param {string} path @returns {Promise<HTMLImageElement>} */
export async function loadImage(path) {
  const image = new Image();
  image.src = path;
  await image.decode();
  return image;
}

/**
 * One layer of the layout as a tinted, transparent picture.
 * @param {string} name @param {string} color @param {number} strength @returns {Promise<HTMLCanvasElement>}
 */
export async function tintedLayer(name, color, strength) {
  const image = await loadImage(`../silicon/layers/${name}.webp`);
  const canvas = document.createElement("canvas");
  canvas.width = image.width;
  canvas.height = image.height;
  const context = canvas.getContext("2d");
  if (context === null) throw new Error("no 2D canvas");
  context.drawImage(image, 0, 0);
  const pixels = context.getImageData(0, 0, image.width, image.height);
  const rgb = [1, 3, 5].map((i) => parseInt(color.slice(i, i + 2), 16));
  const tinted = pixels.data.map((value, i) => (i % 4 === 3 ? Math.min(255, pixels.data[i - 3] * strength) : rgb[i % 4]));
  context.putImageData(new ImageData(tinted, image.width, image.height), 0, 0);
  return canvas;
}

/** Tell the renderer that the figure is complete. */
export const done = () => { document.documentElement.dataset.ready = "true"; };
