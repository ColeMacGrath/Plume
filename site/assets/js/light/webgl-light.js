import { featherMap } from './feather.js';
import { fragment, vertex } from './shader.js';

/** Draws the light with WebGL 2. It has the same methods as StillLight, so either can stand in for the other. */
export class WebGLLight {
  #canvas;
  #gl;
  #places = {};
  #sharpness = 1.5;
  #frames = [];
  #before = null;

  /** Returns null where WebGL 2 is missing or the shader doesn't build. */
  static create(canvas) {
    const light = new WebGLLight(canvas);
    return light.#build() ? light : null;
  }

  constructor(canvas) {
    this.#canvas = canvas;
    canvas.addEventListener('webglcontextlost', event => {
      event.preventDefault();
      canvas.classList.remove('ready');
      this.#gl = null;
    });
    canvas.addEventListener('webglcontextrestored', () => this.#build() && this.onready?.());
  }

  /** Called when the light can be drawn again after the system took the graphics away. */
  onready = null;

  #build() {
    const gl = this.#canvas.getContext('webgl2', { alpha: false, antialias: false, depth: false });
    if (!gl) return false;
    const link = (vertex, fragment) => this.#link(gl, vertex, fragment);
    gl.bindBuffer(gl.ARRAY_BUFFER, gl.createBuffer());
    gl.bufferData(gl.ARRAY_BUFFER, new Float32Array([-1, -1, 3, -1, -1, 3]), gl.STATIC_DRAW);
    if (!featherMap(gl, link)) return false;
    const program = link(vertex, fragment);
    if (!program) return false;
    for (const name of ['Size', 'Time', 'Sky', 'Sun', 'Glow', 'Glass', 'Place', 'Feather', 'Lean', 'Shape', 'Strands'])
      this.#places[name] = gl.getUniformLocation(program, 'u' + name);
    this.#gl = gl;
    return true;
  }

  /** Builds a program and makes it the current one. Every program draws the same one triangle over everything. */
  #link(gl, vertex, fragment) {
    const program = gl.createProgram();
    for (const [kind, source] of [[gl.VERTEX_SHADER, vertex], [gl.FRAGMENT_SHADER, fragment]]) {
      const shader = gl.createShader(kind);
      gl.shaderSource(shader, source);
      gl.compileShader(shader);
      gl.attachShader(program, shader);
    }
    gl.bindAttribLocation(program, 0, 'corner');
    gl.linkProgram(program);
    if (!gl.getProgramParameter(program, gl.LINK_STATUS)) {
      console.error(gl.getProgramInfoLog(program), ...gl.getAttachedShaders(program).map(s => gl.getShaderInfoLog(s)));
      return null;
    }
    gl.useProgram(program);
    gl.enableVertexAttribArray(0);
    gl.vertexAttribPointer(0, 2, gl.FLOAT, false, 0, 0);
    return program;
  }

  /** `lean` is where the pointer pulls the glass, and `strands` how far each of the three sways. `seconds` is the time since the last frame. */
  draw(scene, { time, lean, strands, seconds }) {
    const gl = this.#gl, at = this.#places;
    if (!gl) return;
    this.#adapt(seconds);
    // Plain displays also get some extra sharpness, because thin glass edges need it.
    const sharp = this.#sharpness;
    const width = Math.round(this.#canvas.clientWidth * sharp), height = Math.round(this.#canvas.clientHeight * sharp);
    if (!width || !height) return;
    if (this.#canvas.width !== width || this.#canvas.height !== height) {
      this.#canvas.width = width;
      this.#canvas.height = height;
    }
    gl.viewport(0, 0, width, height);
    // Below and above the window the picture goes on, for browsers that show the page behind their bars.
    const under = Math.round(-this.#canvas.offsetTop * sharp);
    gl.uniform3f(at.Size, width, height - 2 * under, under);
    gl.uniform1f(at.Time, time);
    gl.uniform3fv(at.Sky, scene.sky);
    gl.uniform3fv(at.Sun, scene.sun);
    gl.uniform3fv(at.Glow, scene.glow);
    gl.uniform3fv(at.Glass, scene.glass);
    gl.uniform3fv(at.Place, scene.place);
    gl.uniform4fv(at.Feather, scene.feather);
    gl.uniform2fv(at.Lean, lean);
    gl.uniform3fv(at.Strands, strands);
    gl.uniform4fv(at.Shape, scene.shape);
    gl.drawArrays(gl.TRIANGLES, 0, 3);
    this.#canvas.classList.add('ready');
  }

  /**
   * Gives up sharpness when frames take too long, and takes it back when that didn't help. A device in Low Power
   * Mode shows 30 frames per second whatever Plume draws, and must not get a blurred picture for it.
   */
  #adapt(seconds) {
    if (this.#frames === null) return;
    this.#frames.push(seconds);
    if (this.#frames.length < 40) return;
    const usual = this.#frames.sort((a, b) => a - b)[20];
    this.#frames = [];
    if (this.#before && usual > this.#before.usual * 0.85) {
      this.#sharpness = this.#before.sharpness;
      this.#frames = null;
    } else if (usual > 0.021 && this.#sharpness > 0.7) {
      this.#before = { usual, sharpness: this.#sharpness };
      this.#sharpness *= 0.75;
    } else {
      this.#before = null;
    }
  }
}
