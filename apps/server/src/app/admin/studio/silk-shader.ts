/** 将实际布面网格的位置、法线和经线切向传到相机空间。 */
export const silkVertex = `
attribute vec3 along;
attribute float ambient;
varying float openSky;
varying vec3 point, face, warp;
varying vec2 weave;

// 正交相机分块渲染仅改变投影，不改变观察空间下的布面和光向。
void main() {
  vec4 eye = modelViewMatrix * vec4(position, 1.);
  point = eye.xyz;
  face = normalMatrix * normal;
  warp = normalMatrix * along;
  openSky = ambient;
  weave = uv;
  gl_Position = projectionMatrix * eye;
}`;

/** 沿经纬两个方向使用不同宽度的丝光反射，保留背光面染色与暗褶。 */
export const silkFragment = `
uniform vec3 dye[4], lamp;
uniform vec2 pixelOrigin;
uniform float gloss;
uniform bool refined;
varying float openSky;
varying vec3 point, face, warp;
varying vec2 weave;

// 沿丝束方向拉长反射，光泽越强，横向光带越窄。
float sheen(vec3 n, vec3 t, vec3 b, vec3 direction) {
  vec3 h = normalize(direction + vec3(0.,0.,1.));
  vec2 slope = vec2(dot(h,t),dot(h,b)) / vec2(.62,mix(.46,.125,gloss));
  return exp(-dot(slope,slope)) * smoothstep(.08,.76,dot(n,h));
}

// 采用完整输出的像素位置作抖动，避免对渐变量化时引入色带。
float grain(vec2 pixel) {
  vec3 p = fract(pixel.xyx * vec3(.1031,.1030,.0973));
  p += dot(p,p.yzx + 33.33);
  return fract((p.x + p.y) * p.z) - .5;
}

// 以调色板中的显示颜色插值，暗部与反射都有确定上限。
void main() {
  vec3 n = normalize(face) * (gl_FrontFacing ? 1. : -1.);
  vec3 t = normalize(warp - n * dot(n,warp));
  vec3 b = normalize(cross(n,t));
  vec3 bounce = normalize(vec3(-lamp.xy,.34));
  float front = dot(n,lamp);
  float back = dot(n,bounce);
  float depth = smoothstep(-.28,.32,point.z + 3.);
  float fresnel = pow(1. - clamp(n.z,0.,1.), 2.);
  float softbox = .62 + .38 * cos(2.5 * point.x - 2.15 * point.y);
  float diffuse = clamp(.12 + .38*front + .34*depth + .25*openSky + .17*back,0.,1.);
  vec3 color = mix(dye[0],dye[1],smoothstep(.17,.61,diffuse));
  color = mix(color,dye[2],smoothstep(.5,1.12,diffuse) * .94);
  float mainLight = sheen(n,t,b,lamp) * softbox;
  float fill = sheen(n,t,b,bounce) * (.95 - .65 * softbox);
  float highlight = (.32 + .65 * gloss) * (mainLight + fill);
  float grazing = fresnel * (.22 + .46 * gloss) * max(front,0.);
  float satin = pow(1. - abs(dot(t,lamp)),3.) * .33 * depth;
  if (refined) {
    // 褶缝接收相邻亮面的柔和反射，降低深褶与亮带之间的反差。
    float scattered = (.35 + .65 * max(back,0.)) * (1. - openSky);
    color = mix(color,dye[2],.31 * scattered);
    // 两侧条形柔光源在经向产生较宽的丝光，压低正面镜面热点。
    vec3 side = normalize(vec3(-lamp.y,lamp.x,.64));
    float ribbon = sheen(n,t,b,side) + sheen(n,t,b,vec3(-side.xy,side.z));
    highlight = highlight * .72 + ribbon * (.08 + .16 * gloss) * (.35 + .65 * depth);
    grazing *= .68;
    satin *= .7;
  }
  color = mix(color,dye[3],clamp((highlight + grazing + satin) * openSky,0.,.97));
  float ambient = smoothstep(.03,.68,openSky);
  color = mix(dye[0],color,refined ? .3 + .7 * ambient : ambient);
  // 纤维粗细随经纬变化，频率超过采样能力时渐隐，避免缩小后出现规则条纹。
  vec2 thread = weave * vec2(48., 3250.);
  float visible = 1. - smoothstep(.28,.82,fwidth(thread.y));
  float fiber = mix(grain(floor(thread)),grain(floor(thread) + vec2(1.,0.)),fract(thread.x));
  color += .029 * visible * fiber + .008 * grain(gl_FragCoord.xy + pixelOrigin);
  gl_FragColor = vec4(color,1.);
}`;
