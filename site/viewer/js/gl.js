/** Small WebGL2 layer: lit boxes drawn by instancing, and textured flat sheets. */

/** @typedef {[number, number, number]} Rgb channels 0..1 */
/** @typedef {{vao: WebGLVertexArrayObject, count: number}} Boxes */

const BOX_VERTEX = `#version 300 es
layout(location = 0) in vec3 corner;
layout(location = 1) in vec3 normal;
layout(location = 2) in vec3 origin;
layout(location = 3) in vec3 size;
uniform mat4 matrix;
uniform float lift;
out vec3 face;
void main() {
  face = normal;
  gl_Position = matrix * vec4(origin + corner * size + vec3(0.0, 0.0, lift), 1.0);
}`;

const BOX_FRAGMENT = `#version 300 es
precision highp float;
in vec3 face;
uniform vec3 color;
out vec4 result;
void main() {
  float light = 0.42 + 0.58 * max(0.0, dot(normalize(face), normalize(vec3(-0.35, -0.55, 0.9))));
  result = vec4(color * light * 1.08, 1.0);
}`;

const SHEET_VERTEX = `#version 300 es
layout(location = 0) in vec2 corner;
uniform mat4 matrix;
uniform vec2 extent;
uniform float lift;
out vec2 uv;
void main() {
  uv = vec2(corner.x, 1.0 - corner.y);
  gl_Position = matrix * vec4(corner * extent, lift, 1.0);
}`;

const SHEET_FRAGMENT = `#version 300 es
precision highp float;
in vec2 uv;
uniform sampler2D layer;
uniform vec3 color;
uniform float strength;
out vec4 result;
void main() {
  vec2 edge = min(uv, 1.0 - uv) / fwidth(uv);
  float outline = 1.0 - smoothstep(0.8, 2.2, min(edge.x, edge.y));
  float ink = texture(layer, uv).r * strength;
  result = vec4(color, max(0.06 + ink * 0.94, outline * 0.8));
}`;

/** @param {WebGL2RenderingContext} gl @param {number} kind @param {string} source */
function compile(gl, kind, source) {
  const shader = gl.createShader(kind);
  if (shader === null) throw new Error("could not create a shader");
  gl.shaderSource(shader, source);
  gl.compileShader(shader);
  if (!gl.getShaderParameter(shader, gl.COMPILE_STATUS)) {
    throw new Error(`shader: ${gl.getShaderInfoLog(shader)}`);
  }
  return shader;
}

/** @param {WebGL2RenderingContext} gl @param {string} vertex @param {string} fragment @param {string[]} names */
function program(gl, vertex, fragment, names) {
  const handle = gl.createProgram();
  gl.attachShader(handle, compile(gl, gl.VERTEX_SHADER, vertex));
  gl.attachShader(handle, compile(gl, gl.FRAGMENT_SHADER, fragment));
  gl.linkProgram(handle);
  if (!gl.getProgramParameter(handle, gl.LINK_STATUS)) {
    throw new Error(`program: ${gl.getProgramInfoLog(handle)}`);
  }
  const uniforms = Object.fromEntries(names.map((name) => [name, gl.getUniformLocation(handle, name)]));
  return { handle, uniforms };
}

/** @returns {Float32Array} 36 vertices: position then normal */
function cube() {
  const faces = [0, 1, 2].flatMap((axis) => [0, 1].map((side) => ({ axis, side })));
  const corners = [[0, 0], [1, 0], [1, 1], [0, 0], [1, 1], [0, 1]];
  return new Float32Array(faces.flatMap(({ axis, side }) => corners.flatMap(([u, v]) => {
    const position = [0, 0, 0];
    position[axis] = side;
    position[(axis + 1) % 3] = u;
    position[(axis + 2) % 3] = v;
    const normal = [0, 0, 0];
    normal[axis] = side * 2 - 1;
    return [...position, ...normal];
  })));
}

/** @param {WebGL2RenderingContext} gl @param {Float32Array} data */
function buffer(gl, data) {
  gl.bindBuffer(gl.ARRAY_BUFFER, gl.createBuffer());
  gl.bufferData(gl.ARRAY_BUFFER, data, gl.STATIC_DRAW);
}

/** @param {WebGL2RenderingContext} gl @param {number} slot @param {number} size @param {number} stride @param {number} offset @param {number} step */
function attribute(gl, slot, size, stride, offset, step) {
  gl.enableVertexAttribArray(slot);
  gl.vertexAttribPointer(slot, size, gl.FLOAT, false, stride * 4, offset * 4);
  gl.vertexAttribDivisor(slot, step);
}

/** Wraps one canvas. */
export class Renderer {
  /** @param {HTMLCanvasElement} canvas */
  constructor(canvas) {
    const gl = canvas.getContext("webgl2", { antialias: true, preserveDrawingBuffer: true });
    if (gl === null) throw new Error("This browser has no WebGL2.");
    this.gl = gl;
    this.canvas = canvas;
    this.box = program(gl, BOX_VERTEX, BOX_FRAGMENT, ["matrix", "lift", "color"]);
    this.sheet = program(gl, SHEET_VERTEX, SHEET_FRAGMENT, ["matrix", "extent", "lift", "layer", "color", "strength"]);
    this.square = gl.createVertexArray();
    gl.bindVertexArray(this.square);
    buffer(gl, new Float32Array([0, 0, 1, 0, 0, 1, 1, 1]));
    attribute(gl, 0, 2, 2, 0, 0);
  }

  /** @param {Float32Array} instances x y z width depth height for each box @returns {Boxes} */
  boxes(instances) {
    const { gl } = this;
    const vao = gl.createVertexArray();
    gl.bindVertexArray(vao);
    buffer(gl, cube());
    attribute(gl, 0, 3, 6, 0, 0);
    attribute(gl, 1, 3, 6, 3, 0);
    buffer(gl, instances);
    attribute(gl, 2, 3, 6, 0, 1);
    attribute(gl, 3, 3, 6, 3, 1);
    return { vao, count: instances.length / 6 };
  }

  /** @param {ImageBitmap} image @returns {WebGLTexture} */
  texture(image) {
    const { gl } = this;
    const handle = gl.createTexture();
    gl.bindTexture(gl.TEXTURE_2D, handle);
    gl.texImage2D(gl.TEXTURE_2D, 0, gl.R8, gl.RED, gl.UNSIGNED_BYTE, image);
    gl.generateMipmap(gl.TEXTURE_2D);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, gl.LINEAR_MIPMAP_LINEAR);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_S, gl.CLAMP_TO_EDGE);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_T, gl.CLAMP_TO_EDGE);
    const sharp = gl.getExtension("EXT_texture_filter_anisotropic");
    if (sharp !== null) gl.texParameterf(gl.TEXTURE_2D, sharp.TEXTURE_MAX_ANISOTROPY_EXT, 8);
    return handle;
  }

  /** @param {Rgb} background */
  begin(background) {
    const { gl, canvas } = this;
    const scale = window.devicePixelRatio || 1;
    canvas.width = Math.round(canvas.clientWidth * scale);
    canvas.height = Math.round(canvas.clientHeight * scale);
    gl.viewport(0, 0, canvas.width, canvas.height);
    gl.clearColor(background[0], background[1], background[2], 1);
    gl.clear(gl.COLOR_BUFFER_BIT | gl.DEPTH_BUFFER_BIT);
    gl.enable(gl.DEPTH_TEST);
    gl.blendFunc(gl.SRC_ALPHA, gl.ONE_MINUS_SRC_ALPHA);
  }

  /** @param {Boxes} boxes @param {Float32Array} matrix @param {Rgb} color @param {number} lift */
  drawBoxes(boxes, matrix, color, lift) {
    const { gl, box } = this;
    gl.disable(gl.BLEND);
    gl.depthMask(true);
    gl.useProgram(box.handle);
    gl.uniformMatrix4fv(box.uniforms.matrix, false, matrix);
    gl.uniform3fv(box.uniforms.color, color);
    gl.uniform1f(box.uniforms.lift, lift);
    gl.bindVertexArray(boxes.vao);
    gl.drawArraysInstanced(gl.TRIANGLES, 0, 36, boxes.count);
  }

  /** @param {WebGLTexture} layer @param {Float32Array} matrix @param {Rgb} color @param {number} lift @param {[number, number]} extent @param {number} strength */
  drawSheet(layer, matrix, color, lift, extent, strength) {
    const { gl, sheet } = this;
    gl.enable(gl.BLEND);
    gl.depthMask(false);
    gl.useProgram(sheet.handle);
    gl.uniformMatrix4fv(sheet.uniforms.matrix, false, matrix);
    gl.uniform2fv(sheet.uniforms.extent, extent);
    gl.uniform1f(sheet.uniforms.lift, lift);
    gl.uniform1f(sheet.uniforms.strength, strength);
    gl.uniform3fv(sheet.uniforms.color, color);
    gl.bindTexture(gl.TEXTURE_2D, layer);
    gl.bindVertexArray(this.square);
    gl.drawArrays(gl.TRIANGLE_STRIP, 0, 4);
    gl.depthMask(true);
  }
}
