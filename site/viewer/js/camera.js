/** Orbit camera. State is a plain object; every change returns a new one. */
import { cross, lookAt, multiply, normalize, perspective, sub } from "./math.js";

/** @typedef {import("./math.js").Vec3} Vec3 */
/** @typedef {{yaw: number, pitch: number, distance: number, target: Vec3}} Camera angles in degrees */

const FOV = 26 * Math.PI / 180;
const UP = /** @type {Vec3} */ ([0, 0, 1]);
const MIN_PITCH = 6;
const MAX_PITCH = 89;

/** @param {number} value @param {number} low @param {number} high */
const clamp = (value, low, high) => Math.min(high, Math.max(low, value));

/** @param {Camera} camera @returns {Vec3} */
export function eyeOf(camera) {
  const yaw = camera.yaw * Math.PI / 180;
  const pitch = camera.pitch * Math.PI / 180;
  const flat = Math.cos(pitch) * camera.distance;
  return [
    camera.target[0] + Math.sin(yaw) * flat,
    camera.target[1] - Math.cos(yaw) * flat,
    camera.target[2] + Math.sin(pitch) * camera.distance,
  ];
}

/** @param {Camera} camera @param {number} aspect @returns {Float32Array} */
export function viewProjection(camera, aspect) {
  const projection = perspective(FOV, aspect, camera.distance / 50, camera.distance * 6);
  return multiply(projection, lookAt(eyeOf(camera), camera.target, UP));
}

/** @param {Camera} camera @param {number} dx pixels @param {number} dy pixels @returns {Camera} */
export function orbit(camera, dx, dy) {
  return { ...camera, yaw: camera.yaw - dx * 0.25, pitch: clamp(camera.pitch + dy * 0.25, MIN_PITCH, MAX_PITCH) };
}

/** @param {Camera} camera @param {number} dx @param {number} dy @param {number} height @returns {Camera} */
export function pan(camera, dx, dy, height) {
  const scale = 2 * camera.distance * Math.tan(FOV / 2) / height;
  const yaw = camera.yaw * Math.PI / 180;
  const target = /** @type {Vec3} */ ([
    camera.target[0] - (dx * Math.cos(yaw) + dy * Math.sin(yaw)) * scale,
    camera.target[1] - (dx * Math.sin(yaw) - dy * Math.cos(yaw)) * scale,
    camera.target[2],
  ]);
  return { ...camera, target };
}

/** @param {Camera} camera @param {number} factor @param {number} size scene width @returns {Camera} */
export function zoom(camera, factor, size) {
  return { ...camera, distance: clamp(camera.distance * factor, size * 0.08, size * 6) };
}

/**
 * Where the ray through a pixel meets the plane z = height.
 * @param {Camera} camera @param {number} nx -1..1 @param {number} ny -1..1 @param {number} aspect @param {number} height
 * @returns {[number, number] | null}
 */
export function groundPoint(camera, nx, ny, aspect, height) {
  const eye = eyeOf(camera);
  const forward = normalize(sub(camera.target, eye));
  const right = normalize(cross(forward, UP));
  const up = cross(right, forward);
  const half = Math.tan(FOV / 2);
  const ray = [0, 1, 2].map((i) => forward[i] + right[i] * nx * half * aspect + up[i] * ny * half);
  if (ray[2] >= 0) return null;
  const t = (height - eye[2]) / ray[2];
  return [eye[0] + ray[0] * t, eye[1] + ray[1] * t];
}
