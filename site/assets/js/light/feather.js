/**
 * The feather of Plume's icon: three strands of glass that meet in the quill, back to front ocean, violet and ember.
 * Their outlines come from Plume.icon, on its canvas of 1024. A curve runs through these points.
 */
const strands = [
  '288.5 936.3 292 923.7 316 864.5 338.1 804.5 346.7 792.3 357.2 781.6 370.4 736 375.6 688.4 369.5 641 355.9 595 328.4 519.8 314 474 304.8 427 303.1 395.1 306.1 363.3 314.6 332.5 328.8 303.9 337.9 290.8 348.1 278.5 371.4 256.6 397.4 238.1 454.2 208.8 514.1 186.2 650.7 140.9 724 108.9 764.4 86.7 771.2 92.2 767.8 122.9 752.1 168.2 727.9 209.5 707.7 234.3 673.2 267.6 588.1 340.3 548.4 390.3 530.4 434.5 525.3 466.1 525.3 498 532.2 545.4 547 607.7 554.9 655 553.3 686.8 541.5 716.2 507.4 749.2 449.9 777 404.1 791.3 389 796.2 375.7 804 367.6 816.7 321.5 935.9 301 945.3 289.5 938.5',
  '289 936.6 292 923.7 321.6 849.5 337.6 804.3 338.6 789.3 334 774.5 326.9 760.2 315.8 730.4 313.8 698.7 317 683.1 330.7 654.4 361.7 617.9 408.1 573.9 429.8 550.4 448.6 524.5 462.9 496 472.4 465.5 479.9 418.1 486.2 338.4 492.6 290.8 504.7 244.4 517.1 215 533.5 187.6 553.9 163 577.8 141.8 604.3 124 647.7 103.5 709.3 86.5 756.8 82.4 767.8 86.2 762.3 94.5 751.2 105.6 709.8 154.2 676.6 208.8 660.4 253.9 654.1 285.3 651 333.1 655.8 396.9 674.8 507.2 677.3 570.9 660.1 615 623.9 645.8 566 672.9 491.4 701.8 447.6 721.4 419.8 737.1 393.9 755.9 372 778.9 368.1 792.8 369.3 807.7 365.3 822.8 337.4 897.7 318.7 941.5 309 947.8 295.5 942.7',
  '289 936.6 292 923.7 316 864.5 342.3 789 341.3 774 334.6 759.7 318.9 731.8 278.9 662.5 258.2 619.2 248.1 588.9 243.1 557.4 243.3 541.4 245.7 525.7 250.2 510.4 265.7 482.6 299.7 449 340.1 423.1 411.9 387.9 470 361.1 512.5 338.8 565.1 302.5 599.7 269.3 630 232.2 677 167.4 718.9 119.1 743.4 98.7 756.6 90 767.7 86.6 770.1 97.4 756.9 176 746.5 271.4 738.8 335 732.1 366.2 721.6 396.4 714.4 410.7 705.8 424.1 684.5 447.8 659.1 467.3 602.9 497.7 530.7 532.1 489.3 556.5 464.1 576.1 442.5 599.5 426.1 626.9 415.6 657.1 405.3 720.2 398.1 751.3 391.9 766 383.4 779.4 375.3 792.7 354.5 852.9 318.7 941.6 309 947.8 295.4 942.7',
];

/** Corners per outline, and texels per side of the map. */
const CORNERS = 170, SIDE = 512;

const vertex = `#version 300 es
in vec2 corner; void main(){ gl_Position=vec4(corner,0.,1.); }`;

/** For every place: how deep it lies inside a strand, and which way the nearest edge faces. */
const fragment = `#version 300 es
precision highp float;
out vec4 result;
uniform vec4 uEdge[${CORNERS}]; uniform int uCount;
void main(){
  vec2 p=gl_FragCoord.xy*2.0; float near=1e9; vec2 face=vec2(0.); bool isInside=false;
  for(int i=0;i<uCount;i++){
    vec4 a=uEdge[i], b=uEdge[(i+1)%uCount]; vec2 along=b.xy-a.xy, to=p-a.xy;
    float t=clamp(dot(to,along)/dot(along,along),0.,1.), away=length(to-along*t);
    if(away<near){ near=away; face=mix(a.zw,b.zw,t); }
    if((a.y>p.y)!=(b.y>p.y) && p.x<along.x*(p.y-a.y)/along.y+a.x) isInside=!isInside;
  }
  result=vec4(isInside?near:-near,normalize(face),1.);
}`;

/** The outline as corners with the direction each one faces: x, y, and the way out. */
export function outline(knots) {
  const v = knots.split(' ').map(Number), count = v.length / 2, at = i => (i + count) % count * 2, points = [];
  for (let i = 0; i < count; i++) for (let step = 0; step < 3; step++) {
    const t = step / 3, [a, b, c, d] = [i - 1, i, i + 1, i + 2].map(at);
    points.push([0, 1].map(k => 0.5 * (2 * v[b + k] + (v[c + k] - v[a + k]) * t
      + (2 * v[a + k] - 5 * v[b + k] + 4 * v[c + k] - v[d + k]) * t * t + (3 * v[b + k] - v[a + k] - 3 * v[c + k] + v[d + k]) * t ** 3)));
  }
  let area = 0;
  points.forEach(([x, y], i) => { const [u, w] = points[(i + 1) % points.length]; area += x * w - u * y; });
  return points.flatMap(([x, y], i) => {
    const [ax, ay] = points.at(i - 1), [bx, by] = points[(i + 1) % points.length], long = Math.hypot(bx - ax, by - ay) * Math.sign(area);
    return [x, y, (by - ay) / long, (ax - bx) / long];
  });
}

/** Measures the feather once on the graphics chip. Returns null where that isn't possible. */
export function featherMap(gl, link) {
  if (!gl.getExtension('EXT_color_buffer_float') && !gl.getExtension('EXT_color_buffer_half_float')) return null;
  const program = link(vertex, fragment), map = gl.createTexture(), frame = gl.createFramebuffer();
  if (!program) return null;
  gl.bindTexture(gl.TEXTURE_2D_ARRAY, map);
  gl.texStorage3D(gl.TEXTURE_2D_ARRAY, 1, gl.RGBA16F, SIDE, SIDE, strands.length);
  for (const side of [gl.TEXTURE_MIN_FILTER, gl.TEXTURE_MAG_FILTER]) gl.texParameteri(gl.TEXTURE_2D_ARRAY, side, gl.LINEAR);
  for (const side of [gl.TEXTURE_WRAP_S, gl.TEXTURE_WRAP_T]) gl.texParameteri(gl.TEXTURE_2D_ARRAY, side, gl.CLAMP_TO_EDGE);
  gl.bindFramebuffer(gl.FRAMEBUFFER, frame);
  gl.viewport(0, 0, SIDE, SIDE);
  let isWhole = true;
  strands.forEach((strand, layer) => {
    const edge = outline(strand);
    gl.framebufferTextureLayer(gl.FRAMEBUFFER, gl.COLOR_ATTACHMENT0, map, 0, layer);
    isWhole &&= gl.checkFramebufferStatus(gl.FRAMEBUFFER) === gl.FRAMEBUFFER_COMPLETE;
    gl.uniform4fv(gl.getUniformLocation(program, 'uEdge'), edge);
    gl.uniform1i(gl.getUniformLocation(program, 'uCount'), edge.length / 4);
    gl.drawArrays(gl.TRIANGLES, 0, 3);
  });
  gl.bindFramebuffer(gl.FRAMEBUFFER, null);
  gl.deleteFramebuffer(frame);
  gl.deleteProgram(program);
  return isWhole ? map : null;
}
