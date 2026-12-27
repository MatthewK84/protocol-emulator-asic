/** Column-major 4x4 matrix helpers. Every function returns a new array. */

/** @typedef {[number, number, number]} Vec3 */
/** @typedef {{x: number, y: number, visible: boolean}} Spot a point on the canvas in CSS pixels */

/** @param {Vec3} a @param {Vec3} b @returns {Vec3} */
export const sub = (a, b) => [a[0] - b[0], a[1] - b[1], a[2] - b[2]];

/** @param {Vec3} a @param {Vec3} b @returns {number} */
export const dot = (a, b) => a[0] * b[0] + a[1] * b[1] + a[2] * b[2];

/** @param {Vec3} a @param {Vec3} b @returns {Vec3} */
export const cross = (a, b) => [
  a[1] * b[2] - a[2] * b[1],
  a[2] * b[0] - a[0] * b[2],
  a[0] * b[1] - a[1] * b[0],
];

/** @param {Vec3} v @returns {Vec3} */
export function normalize(v) {
  const length = Math.hypot(v[0], v[1], v[2]) || 1;
  return [v[0] / length, v[1] / length, v[2] / length];
}

/** @param {number} fovY radians @param {number} aspect @param {number} near @param {number} far */
export function perspective(fovY, aspect, near, far) {
  const f = 1 / Math.tan(fovY / 2);
  const depth = 1 / (near - far);
  return new Float32Array([
    f / aspect, 0, 0, 0,
    0, f, 0, 0,
    0, 0, (far + near) * depth, -1,
    0, 0, 2 * far * near * depth, 0,
  ]);
}

/** @param {Vec3} eye @param {Vec3} target @param {Vec3} up */
export function lookAt(eye, target, up) {
  const z = normalize(sub(eye, target));
  const x = normalize(cross(up, z));
  const y = cross(z, x);
  return new Float32Array([
    x[0], y[0], z[0], 0,
    x[1], y[1], z[1], 0,
    x[2], y[2], z[2], 0,
    -dot(x, eye), -dot(y, eye), -dot(z, eye), 1,
  ]);
}

/** @param {Float32Array} a @param {Float32Array} b @returns {Float32Array} a times b */
export function multiply(a, b) {
  return Float32Array.from({ length: 16 }, (_, i) => {
    const row = i % 4;
    const column = i - row;
    return a[row] * b[column] + a[row + 4] * b[column + 1]
      + a[row + 8] * b[column + 2] + a[row + 12] * b[column + 3];
  });
}

/**
 * Project a world point to CSS pixels.
 * @param {Float32Array} matrix @param {Vec3} p @param {number} width @param {number} height
 * @returns {Spot}
 */
export function project(matrix, p, width, height) {
  const at = (row) => matrix[row] * p[0] + matrix[row + 4] * p[1] + matrix[row + 8] * p[2] + matrix[row + 12];
  const w = at(3);
  if (w <= 0) return { x: 0, y: 0, visible: false };
  return { x: (at(0) / w * 0.5 + 0.5) * width, y: (0.5 - at(1) / w * 0.5) * height, visible: true };
}
