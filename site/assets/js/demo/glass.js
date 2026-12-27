/** At most this many glass shapes at once: three buttons, a strip and its key. */
const MOST = 6;

const vertex = `#version 300 es
in vec2 corner;
void main() { gl_Position = vec4(corner, 0., 1.); }`;

const fragment = `#version 300 es
precision highp float;
out vec4 color;
uniform sampler2D uFirst, uSecond;
uniform vec2 uSize, uTall, uScroll;
uniform float uScale, uDim, uDark, uJoin;
uniform int uMode, uCount;
uniform vec4 uMove, uBox;
uniform vec3 uFinger;
uniform vec2 uCorner;
uniform vec4 uShape[${MOST}], uTint[${MOST}];
uniform float uRound[${MOST}];

float box(vec2 p, vec2 half_, float r) {
  vec2 q = abs(p) - half_ + r;
  return min(max(q.x, q.y), 0.) + length(max(q, 0.)) - r;
}

vec3 first(vec2 p, float blur) { return textureLod(uFirst, vec2(p.x / uSize.x, (p.y + uScroll.x) / uTall.x), blur).rgb; }
vec3 second(vec2 p, float blur) { return textureLod(uSecond, vec2(p.x / uSize.x, (p.y + uScroll.y) / uTall.y), blur).rgb; }

/* What lies under the glass: a page, two pages side by side, a page opening in a circle, or a page held as a card. */
vec3 page(vec2 p, float blur) {
  if (uMode == 1) {
    float x = p.x - uMove.x;
    if (x >= 0. && x <= uSize.x) return first(vec2(x, p.y), blur);
    float other = uMove.x < 0. ? x - uSize.x - 16. : x + uSize.x + 16.;
    return other < 0. || other > uSize.x ? vec3(0.) : second(vec2(other, p.y), blur);
  }
  if (uMode == 2) {
    float d = length(p - uMove.xy) - uMove.z;
    if (d > 0.) return first(p, blur) * (1. - .22 * exp(-d / 14.));
    vec2 away = normalize(p - uMove.xy + .001);
    float edge = exp(d / 15.);
    return second(p - away * edge * 24., blur) + .16 * exp(-abs(d + 1.5) / 1.6);
  }
  if (uMode == 3) {
    vec3 under = mix(first(p, blur), vec3(0.), uCorner.y);
    vec2 middle = uMove.xy, half_ = uMove.zw * .5;
    float d = box(p - middle, half_, uCorner.x);
    under *= 1. - .3 * exp(-max(box(p - middle - vec2(0., 10.), half_, uCorner.x), 0.) / 18.);
    if (d > 1.) return under;
    vec2 q = (p - middle + half_) * uSize.x / uMove.z;
    return mix(under, second(q, blur), smoothstep(.5, -.5, d * uScale));
  }
  return first(p, blur);
}

/* All shapes are one liquid: near ones flow into each other. */
float liquid(vec2 p) {
  float d = 1e4;
  for (int i = 0; i < uCount; i++) {
    float e = box(p - uShape[i].xy, uShape[i].zw, uRound[i]);
    float k = min(uJoin, min(uShape[i].z, uShape[i].w) * 1.2 + .5);
    float h = clamp(.5 + .5 * (d - e) / k, 0., 1.);
    d = mix(d, e, h) - k * h * (1. - h);
  }
  return d;
}

vec4 tint(vec2 p) {
  vec4 sum = vec4(0.);
  float all = 0.;
  for (int i = 0; i < uCount; i++) {
    float w = exp(-max(box(p - uShape[i].xy, uShape[i].zw, uRound[i]), -20.) / 4.);
    sum += uTint[i] * w; all += w;
  }
  vec4 c = sum / max(all, 1e-5);
  for (int i = 0; i < uCount; i++) c = mix(c, uTint[i], smoothstep(3., -8., box(p - uShape[i].xy, uShape[i].zw, uRound[i])));
  return c;
}

vec3 glass(vec2 p, float d) {
  vec2 e = vec2(.7, 0.);
  vec2 n = normalize(vec2(liquid(p + e.xy) - liquid(p - e.xy), liquid(p + e.yx) - liquid(p - e.yx)) + 1e-5);
  float edge = clamp(1. + d / 15., 0., 1.);
  vec2 bend = -n * pow(edge, 2.4) * 26.;
  vec3 c = page(p + bend, 2.6) * .12;
  for (int i = 0; i < 8; i++) {
    float a = float(i) * .7854 + .2, m = i % 2 == 0 ? 1. : .5, s = float(i) / 7. - .5;
    /* Each sample bends a little differently for red and blue, like real glass. */
    c += page(p + bend * (1. + s * .45) + vec2(cos(a), sin(a)) * 7. * m, 2.6) * vec3(.11 + s * .05, .11, .11 - s * .05);
  }
  c *= 1. - uDim;
  vec4 t = tint(p);
  float grey = dot(c, vec3(.3, .59, .11));
  c = mix(vec3(grey), c, 1.3);
  /* The rim keeps more of the page than the middle, so its bent colors stay visible. */
  c = mix(c, t.rgb * (1. - uDim * .45), t.a * (1. - .42 * pow(edge, 3.)));
  float facing = dot(n, normalize(vec2(-.35, -.94))), rim = smoothstep(1.9, 0., abs(d + 1.));
  c += rim * (.1 + .9 * pow(abs(facing), 3.)) * mix(.42, .3, uDark);
  c += pow(edge, 2.) * max(facing, 0.) * mix(.13, .06, uDark);
  c -= smoothstep(1.2, 0., abs(d)) * mix(.2, .0, uDark) * (1. - .5 * abs(facing));
  float finger = length(p - uFinger.xy);
  c += uFinger.z * exp(-finger * finger / 900.) * mix(-.09, .16, uDark);
  return c;
}

void main() {
  vec2 p = vec2(gl_FragCoord.x, uSize.y * uScale - gl_FragCoord.y) / uScale;
  vec3 c = page(p, 0.) * (1. - uDim);
  if (uCount > 0 && p.x > uBox.x && p.y > uBox.y && p.x < uBox.z && p.y < uBox.w) {
    float d = liquid(p);
    c *= 1. - smoothstep(-.5, .5, d) * (.13 * exp(-max(liquid(p - vec2(0., 8.)), 0.) / 13.) + .05 * exp(-max(d, 0.) / 2.));
    if (d < 1.) c = mix(c, glass(p, d), smoothstep(.5, -.5, d * uScale));
  }
  color = vec4(c, 1.);
}`;

const names = ['First', 'Second', 'Size', 'Tall', 'Scroll', 'Scale', 'Dim', 'Dark', 'Join', 'Mode', 'Count', 'Move', 'Box', 'Finger', 'Corner', 'Shape', 'Tint', 'Round'];

/** Draws the pages and the liquid glass over them with WebGL 2. */
export class Glass {
  #gl;
  #at = {};
  #textures = new Map();
  #shape = new Float32Array(MOST * 4);
  #tint = new Float32Array(MOST * 4);
  #round = new Float32Array(MOST);

  /** Returns null where WebGL 2 is missing. */
  static create(canvas) {
    const glass = new Glass(canvas);
    return glass.#build() ? glass : null;
  }

  constructor(canvas) {
    this.canvas = canvas;
    canvas.addEventListener('webglcontextlost', event => { event.preventDefault(); this.#gl = null; this.#textures.clear(); });
    canvas.addEventListener('webglcontextrestored', () => this.#build() && this.onready?.());
  }

  /** Called when it can draw again after the system took the graphics away. */
  onready = null;

  #build() {
    const gl = this.canvas.getContext('webgl2', { alpha: false, antialias: false, depth: false });
    if (!gl) return false;
    const program = gl.createProgram();
    for (const [kind, source] of [[gl.VERTEX_SHADER, vertex], [gl.FRAGMENT_SHADER, fragment]]) {
      const shader = gl.createShader(kind);
      gl.shaderSource(shader, source);
      gl.compileShader(shader);
      gl.attachShader(program, shader);
    }
    gl.linkProgram(program);
    if (!gl.getProgramParameter(program, gl.LINK_STATUS)) {
      console.error(gl.getProgramInfoLog(program), ...gl.getAttachedShaders(program).map(s => gl.getShaderInfoLog(s)));
      return false;
    }
    gl.useProgram(program);
    gl.bindBuffer(gl.ARRAY_BUFFER, gl.createBuffer());
    gl.bufferData(gl.ARRAY_BUFFER, new Float32Array([-1, -1, 3, -1, -1, 3]), gl.STATIC_DRAW);
    const corner = gl.getAttribLocation(program, 'corner');
    gl.enableVertexAttribArray(corner);
    gl.vertexAttribPointer(corner, 2, gl.FLOAT, false, 0, 0);
    for (const name of names) this.#at[name] = gl.getUniformLocation(program, 'u' + name);
    gl.uniform1i(this.#at.First, 0);
    gl.uniform1i(this.#at.Second, 1);
    this.#gl = gl;
    return true;
  }

  /** Gives the graphics chip a picture once. Later uses cost nothing. */
  prepare(picture) {
    const gl = this.#gl;
    if (!gl || this.#textures.has(picture)) return;
    const texture = gl.createTexture();
    gl.activeTexture(gl.TEXTURE2);
    gl.bindTexture(gl.TEXTURE_2D, texture);
    gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, gl.RGBA, gl.UNSIGNED_BYTE, picture.canvas);
    gl.generateMipmap(gl.TEXTURE_2D);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, gl.LINEAR_MIPMAP_LINEAR);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_S, gl.CLAMP_TO_EDGE);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_T, gl.CLAMP_TO_EDGE);
    this.#textures.set(picture, texture);
  }

  /** Frees one picture, or all of them. */
  forget(picture) {
    const gone = picture ? [picture] : [...this.#textures.keys()];
    for (const key of gone) { this.#gl?.deleteTexture(this.#textures.get(key)); this.#textures.delete(key); }
  }

  #use(slot, picture) {
    const gl = this.#gl;
    this.prepare(picture);
    gl.activeTexture(gl.TEXTURE0 + slot);
    gl.bindTexture(gl.TEXTURE_2D, this.#textures.get(picture));
  }

  draw({ width, height, first, second = first, scroll, mode = 0, move = [0, 0, 0, 0], corner = [0, 0], dim, dark, join, finger, shapes }) {
    const gl = this.#gl, at = this.#at;
    if (!gl) return;
    this.#use(0, first);
    this.#use(1, second);
    let low = [1e5, 1e5], high = [-1e5, -1e5], count = 0;
    for (const { x, y, w, h, r, tint } of shapes) {
      if (w < 2 || h < 2 || count === MOST) continue;
      this.#shape.set([x, y, w / 2, h / 2], count * 4);
      this.#tint.set(tint, count * 4);
      this.#round[count++] = Math.min(r, w / 2, h / 2);
      low = [Math.min(low[0], x - w / 2), Math.min(low[1], y - h / 2)];
      high = [Math.max(high[0], x + w / 2), Math.max(high[1], y + h / 2)];
    }
    gl.viewport(0, 0, this.canvas.width, this.canvas.height);
    gl.uniform2f(at.Size, width, height);
    gl.uniform2f(at.Tall, first.height, second.height);
    gl.uniform2fv(at.Scroll, scroll);
    gl.uniform1f(at.Scale, this.canvas.height / height);
    gl.uniform1f(at.Dim, dim);
    gl.uniform1f(at.Dark, dark ? 1 : 0);
    gl.uniform1f(at.Join, join);
    gl.uniform1i(at.Mode, mode);
    gl.uniform4fv(at.Move, move);
    gl.uniform2fv(at.Corner, corner);
    gl.uniform3fv(at.Finger, finger);
    gl.uniform4f(at.Box, low[0] - 50, low[1] - 50, high[0] + 50, high[1] + 60);
    gl.uniform1i(at.Count, count);
    gl.uniform4fv(at.Shape, this.#shape);
    gl.uniform4fv(at.Tint, this.#tint);
    gl.uniform1fv(at.Round, this.#round);
    gl.drawArrays(gl.TRIANGLES, 0, 3);
  }
}
