export const vertex = `#version 300 es
in vec2 corner; void main(){ gl_Position=vec4(corner,0.,1.); }`;

/**
 * The sky, the sun and the feather from Plume's icon in front of them. The strands bend what lies behind them by the
 * same rule as the icon on a real device: a lens 154 deep that moves the picture by up to 650, on a canvas of 1024.
 * From front to back every strand hands the place it looks at to the next one, so their reflections stack up.
 */
export const fragment = `#version 300 es
precision highp float; precision highp sampler2DArray;
out vec4 result;
uniform vec3 uSize; uniform float uTime;
uniform vec3 uSky[3], uSun[3], uGlow, uPlace;
uniform vec4 uFeather, uShape; uniform vec2 uLean; uniform vec3 uGlass, uStrands;
uniform sampler2DArray uMap;

float hash(vec2 p){ p=fract(p*vec2(123.34,456.21)); p+=dot(p,p+45.32); return fract(p.x*p.y); }
float noise(vec2 p){ vec2 i=floor(p),f=fract(p); f=f*f*f*(f*(f*6.-15.)+10.);
  return mix(mix(hash(i),hash(i+vec2(1.,0.)),f.x),mix(hash(i+vec2(0.,1.)),hash(i+1.),f.x),f.y); }
float cloud(vec2 p){ float v=0.,a=.5; mat2 turn=mat2(.8,.6,-.6,.8);
  for(int i=0;i<4;i++){ v+=a*noise(p); p=turn*p*2.03+7.1; a*=.5; } return v; }

/** The sky with its clouds, lit from the sun. */
vec3 air(vec2 p){
  vec3 c=mix(uSky[0],uSky[1],smoothstep(-.05,.55,p.y)); c=mix(c,uSky[2],smoothstep(.45,1.05,p.y));
  float away=length(p-uPlace.xy)/uPlace.z, near=exp(-max(away-1.,0.)*.85);
  vec2 q=p*vec2(1.25,2.1)+vec2(uTime*.012,0.);
  float fold=cloud(q+vec2(3.1,uTime*.01)), n=cloud(q+1.7*fold);
  float bank=smoothstep(.36,.74,n+(p.y-.45)*.28);
  vec3 lit=mix(mix(uSky[1],uGlow,.55),mix(uGlow,uSun[1],.16),near);
  c=mix(c,lit,bank*uShape.z*.8);
  c=mix(c,mix(uSky[0],uSun[2],.22),smoothstep(.5,.28,n)*uShape.z*.3*smoothstep(.2,.9,p.y));
  c=mix(c,uGlow,exp(-max(away-1.,0.)*2.1)*.72);
  if(uShape.w>.01){ vec2 g=p*46.,cell=floor(g); float h=hash(cell); vec2 o=fract(g)-.5-(vec2(hash(cell+3.),hash(cell+9.))-.5)*.7;
    c+=step(.93,h)*smoothstep(.09,.0,length(o))*uShape.w*(.35+.65*fract(h*91.))*smoothstep(.9,.2,p.y)*smoothstep(1.2,2.,away); }
  return c;
}
/** The sun, soft at its edge, because there is always some air in front of it. */
vec3 sun(vec3 c,vec2 p){
  vec2 v=(p-uPlace.xy)/uPlace.z; float d=length(v), body=smoothstep(1.06,.9,d); if(body<=0.) return c;
  float t=dot(v,vec2(.3,.95))*.5+.5+(noise(v*1.6+uTime*.06)-.5)*.24;
  vec3 s=mix(mix(uSun[0],uSun[1],smoothstep(.1,.6,t)),uSun[2],smoothstep(.55,1.,t));
  return mix(c,mix(s,uGlow,pow(min(d,1.),6.)*.5),body);
}

/** Between the canvas of the icon and the window. */
vec2 onCanvas(vec2 p){ vec2 v=(p-uFeather.xy)/uFeather.z*1024.; float s=sin(uFeather.w),c=cos(uFeather.w); return vec2(c*v.x+s*v.y,c*v.y-s*v.x)+512.; }
vec2 inWindow(vec2 g){ vec2 v=(g-512.)*uFeather.z/1024.; float s=sin(uFeather.w),c=cos(uFeather.w); return vec2(c*v.x-s*v.y,s*v.x+c*v.y)+uFeather.xy; }

/**
 * Depth below the edge of a strand, and the way out. Every strand sways by an angle of its own. It is fixed at the
 * quill and bends more towards the tip, so the three move freely and still are one feather.
 */
vec3 strand(vec2 g,float layer){
  const vec2 root=vec2(338.,815.);
  float reach=clamp((root.y-g.y)/730.,0.,1.2), angle=(layer<.5?uStrands.x:layer<1.5?uStrands.y:uStrands.z)*reach*(1.6-.6*reach);
  float co=cos(angle), si=sin(angle); g-=root; g=vec2(co*g.x+si*g.y,co*g.y-si*g.x)+root;
  // A cubic mix of the neighbors, from four reads. Plain reads leave steps where a reflection folds.
  vec2 u=g/1024.,k=clamp(u,.004,.996),at=k*512.-.5,f=fract(at); at-=f;
  vec2 a=(1.-f)*(1.-f)*(1.-f)/6.,d=f*f*f/6.,b=(4.-6.*f*f+3.*f*f*f)/6.,c=1.-a-b-d,s=a+b,t=c+d;
  vec2 lo=(at-.5+b/s)/512.,hi=(at+1.5+d/t)/512.;
  vec4 m=(texture(uMap,vec3(lo,layer))*s.x+texture(uMap,vec3(hi.x,lo.y,layer))*t.x)*s.y+(texture(uMap,vec3(lo.x,hi.y,layer))*s.x+texture(uMap,vec3(hi,layer))*t.x)*t.y;
  return vec3(m.x-length(u-k)*1024.,co*m.y-si*m.z,si*m.y+co*m.z);
}
float bend(float d){ float u=max(0.,1.-max(d,0.)/153.6); return 650.*(1.-sqrt(max(0.,1.-u*u))); }
/** How much closer together the lens puts things. Edges seen through it get wider by this, so they stay smooth. */
float squeeze(float d){ float u=clamp(1.-d/153.6,0.,.995); return 1.+4.23*u/sqrt(1.-u*u); }
/**
 * A strand's own light. Its very edge is a little darker, then comes a fine bright line where it faces the light or
 * turns away from it. On the tile this is as quiet as in the icon. In the open sky it catches more light.
 */
vec3 shine(vec3 c,vec3 m,float line,vec2 light){
  float side=dot(m.yz,light), w=max(2.4,line*1.1), open=1.-uGlass.z;
  float rim=smoothstep(w*1.5,0.,abs(m.x-w*2.))*(.22+.78*side*side);
  c*=1.-.16*smoothstep(w*1.6,0.,abs(m.x));
  c+=(1.-c)*rim*mix(.24,.6,open);
  c+=(1.-c)*smoothstep(40.,0.,m.x)*max(side,0.)*step(0.,m.x)*mix(.03,.2,open);
  return c-c*smoothstep(30.,0.,m.x)*max(-side,0.)*step(0.,m.x)*.1*open;
}
float night(){ return clamp((uGlass.x-.68)/.05,0.,1.); }
/** The tile of the icon. */
float tile(vec2 g){ vec2 q=max(abs(g-512.)-232.,0.)/280.; return (1.-pow(pow(q.x,2.7)+pow(q.y,2.7),1./2.7))*280.; }

vec3 behind(vec2 g,float line){
  vec2 p=inWindow(g); vec3 c=sun(air(p),p);
  if(uGlass.z>.001){
    float d=tile(g), here=smoothstep(-line,line,d)*uGlass.z;
    c=mix(c,c*vec3(.42,.38,.62),.55*uGlass.z*pow(smoothstep(-130.,40.,tile(g-vec2(0.,46.))),2.)*(1.-here));
    vec3 t=mix(mix(vec3(.984,.992,1.),vec3(.859,.898,.941),clamp(g.y/1024.,0.,1.)),mix(vec3(.169,.11,.431),vec3(.043,.031,.141),clamp(g.y/1024.,0.,1.)),night());
    t+=(1.-t)*mix(1.,.42,night())*(smoothstep(60.,0.,d)*.3+smoothstep(9.,5.,d)*.7)*(.15+.85*abs(dot(normalize(g-512.),vec2(-.3,-.95))));
    c=mix(c,t,here);
  }
  return c;
}
/** The colored shadow a strand leaves on what lies behind it. In the dark it is a faint light of its color. */
vec3 shadow(vec3 c,vec2 g,float layer,vec3 ink){ float d=strand(g-vec2(8.,22.),layer).x; float s=smoothstep(-42.,40.,d); return mix(mix(c,c*mix(ink,vec3(.3,.27,.5),.4),s*.36),c*(1.-s*.3)+ink*s*.13,night()); }
vec3 ramp(vec3 a,vec3 b,float y){ return mix(a,b,clamp((y-86.)/862.,0.,1.)); }

void main(){
  vec2 p=vec2(gl_FragCoord.x-.5*uSize.x,uSize.y+uSize.z-gl_FragCoord.y)/uSize.y;
  vec2 g=onCanvas(p), light=normalize(vec2(-.55,-.84)+uLean*.5); float line=.75*1024./(uSize.y*uFeather.z);
  vec3 c;
  vec2 span=abs(g-512.);
  if(max(span.x,span.y)>700.) c=sun(air(p),p);
  else {
    // Front to back: where does each strand look? The pointer shifts them against each other, but not at the quill.
    vec3 e=strand(g,2.); float inE=smoothstep(-line,line,e.x), lineV=line;
    vec2 gv=g; if(e.x>0.){ gv-=e.yz*bend(e.x); lineV=min(line*squeeze(e.x),14.); }
    vec2 pull=uLean*clamp((815.-g.y)/500.,0.,1.), sv=gv+pull*9.; vec3 v=strand(sv,1.); float inV=smoothstep(-lineV,lineV,v.x), lineO=lineV;
    vec2 go=gv; if(v.x>0.){ go-=v.yz*bend(v.x); lineO=min(lineV*squeeze(v.x),18.); }
    vec2 so=go+pull*18.; vec3 o=strand(so,0.); float inO=smoothstep(-lineO,lineO,o.x);
    // Back to front: what does it see there?
    c=behind(go,lineO);
    vec3 ocean=ramp(vec3(.416,.282,1.),vec3(.133,.651,1.),so.y), violet=ramp(vec3(1.,.333,.722),vec3(.545,.239,1.),sv.y), ember=ramp(vec3(1.,.627,.165),vec3(1.,.184,.471),g.y);
    if(inO<1.) c=shadow(c,so,0.,ocean);
    c=mix(c,shine(ocean,o,lineO,light),inO);
    if(inV<1.) c=shadow(c,sv,1.,violet);
    c=mix(c,shine(mix(c,violet,uGlass.x),v,lineV,light),inV);
    if(inE<1.) c=shadow(c,g,2.,ember);
    c=mix(c,shine(mix(c,ember,uGlass.y),e,line,light),inE);
  }
  // A little grain hides the steps between neighboring colors.
  c+=(hash(gl_FragCoord.xy)-.5)/170.;
  result=vec4(c,1.);
}`;
