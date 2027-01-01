/** 单个全屏三角形覆盖当前瓦片，避免对角拼接与额外顶点缓冲。 */
export const vertexSource = `#version 300 es
// 直接从顶点序号取得覆盖裁切空间的三个顶点。
void main() {
  vec2 xy = vec2(gl_VertexID == 1 ? 3.0 : -1.0, gl_VertexID == 2 ? 3.0 : -1.0);
  gl_Position = vec4(xy, 0.0, 1.0);
}`;

/** 正交视角下的三层弧面玻璃。以画幅短边为单位计算倒角、折射和散射宽度。 */
export const fragmentSource = `#version 300 es
precision highp float;
uniform vec2 size, origin, sun;
uniform vec3 deep, sky, tint, light;
uniform vec4 form, motion;
uniform float frost, transmission, position;
uniform int composition;
uniform bool refined;
out vec4 result;

// 将采样点转入曲面的局部坐标系。
vec2 turn(vec2 p, float angle) {
  float s = sin(angle), c = cos(angle);
  return mat2(c,-s,s,c) * p;
}

// 椭圆隐式函数除以梯度长度，让长轴和短轴两端的倒角等宽。
float oval(vec2 p, vec2 radius) {
  vec2 q = p / radius;
  return (dot(q,q)-1.) / sqrt(.25 + 4. * dot(q / radius,q / radius));
}

// 六种独立轮廓，返回外正内负的距离。第 0 层最靠近观察者。
float distanceToPane(vec2 p, int i) {
  if (composition == 0) {
    vec2 q = turn(p, (i == 0 ? -.28 : (i == 1 ? .16 : -.13)) + motion[i] * .35);
    float k = 2.6 + form.z * .8;
    if (i == 0) return q.y + .32 - .18 * cos(k * q.x + 1.15 + form.y);
    if (i == 1) return q.y + .04 - .24 * sin(k * q.x + .48 + form.w);
    return q.y - .21 - .16 * cos(k * q.x + 1.7 + form.x);
  }
  if (composition == 1) {
    vec2 q = turn(p, .58 + motion.x * .4);
    q.y += .065 * sin(q.x * 3. + form.w);
    if (i == 0) {
      float d = oval(q - vec2(.09,-.34), vec2(.78 + form.z * .22,.48));
      float radius = .146 + .045 * motion.y;
      return sqrt(d*d + .0049) - radius;
    }
    if (i == 1) return oval(turn(q + vec2(.17,.08), -.74), vec2(.35 + form.y * .08,.84));
    return oval(q - vec2(.01,-.14), vec2(1.24,.65 + motion.z * .12));
  }
  if (composition == 3) {
    // 月相。让小圆盘浮在大弧面前，偏心量决定露出的弦月宽度。
    vec2 q = turn(p, motion.z * .42);
    vec2 center = vec2(.11 * motion.x, .15 * form.y);
    float radius = .37 + .075 * form.z;
    if (i == 0) return length(q - center) - radius;
    if (i == 1) return length(q - center + vec2(.19 + .09 * form.w,.09)) - radius - .055;
    return length(q - vec2(1.15,-.89)) - 1.04 - .16 * motion.y;
  }
  if (composition == 4) {
    // 飞羽。三片弧形薄片从同一侧展开，尖端逐层错开。
    vec2 q = turn(p + vec2(.76,.25), .12 + float(i) * .32 + .08 * motion[i]);
    q.y -= (.35 + .12 * form.x) * q.x * (q.x - 1.);
    float span = .77 + .13 * form[i];
    // 羽轴到羽尖用连续二次曲面过渡，避免距离梯度突变在透明面上留下切线。
    float halfWidth = .157 + .036 * motion.w;
    vec2 uv = (q - vec2(span * .72,0.)) / vec2(span,halfWidth);
    return (dot(uv,uv) - 1.) * halfWidth * (.52 + .44 * uv.x * uv.x);
  }
  if (composition == 5) {
    // 拱门。圆顶与平行直边相切，远处的门洞略微偏向光源。
    float layer = float(i);
    vec2 q = p - vec2(.045 * layer * form.y, -.16 + .09 * motion.y + .057 * layer);
    q.y = max(q.y,0.);
    return sqrt(dot(q,q) + .0025) - (.235 + .06 * form.w + (.175 + .04 * motion.z) * layer);
  }
  vec2 q = p + vec2(.08,.43);
  float angle = (i == 0 ? .23 : (i == 1 ? 1.06 : 2.08)) + motion[i] * .43;
  q = turn(q, angle);
  q.y += (.12 + .1 * form.y) * sin(3.7 * q.x);
  return oval(q - vec2(.33,0.), vec2(.62 + .16 * form[i], .24 + .09 * motion.w));
}

// 光线穿过前层时累计横向偏移和散射半径，背后的边缘随距离变软。
struct Ray {
  vec2 point;
  float blur;
};

// 一层玻璃对背景的透射权重、表面颜色与落在后方的软阴影。
struct Pane {
  vec3 color;
  float opacity;
  float shadow;
};

// 按曲面法线求折射方向，在倒角处单独保留窄轮廓和柔和的内反射。
Pane samplePane(inout Ray ray, int i, float px, vec2 lamp) {
  vec2 p = ray.point;
  float d = distanceToPane(p, i);
  float eps = .0006;
  vec2 normal = vec2(distanceToPane(p + vec2(eps,0.),i) - d,
                     distanceToPane(p + vec2(0.,eps),i) - d);
  // 环形中心线与花瓣中心的梯度反向，用连续衰减避免在磨砂面上形成硬切线。
  float softness = .00009 + .00055 * smoothstep(.02, .08, -d);
  normal /= sqrt(dot(normal,normal) + softness*softness);
  float depth = max(0., -d);
  float bevel = .019 + .028 * frost;
  float edge = 1. - smoothstep(0., bevel, depth);
  float face = (.19 + .15 * cos(3.6 * p.x + 4. * p.y + float(i)*2.)) * exp(-depth*4.);
  vec3 n = normalize(vec3(normal * (face + 1.35 * edge), 1.));
  vec3 through = refract(vec3(0.,0.,-1.), n, .69);
  float lit = dot(normal, lamp);
  float width = px * .65 + ray.blur;
  float cover = 1. - smoothstep(-width, width, d);
  float reflection = .5 + .5 * cos(4.7 * dot(p, vec2(-lamp.y,lamp.x)) + float(i)*2.3 + form.w);
  float glow = clamp(.17 + .64 * dot(p, lamp) + .61 * reflection,0.,1.);
  vec3 sheet = mix(deep, tint, smoothstep(.0,.65,glow));
  sheet = mix(sheet, sky, smoothstep(.56,1.02,glow) * .94);
  float diffuse = exp(-depth / (.064 + .185 * frost));
  sheet = mix(sheet, light, (.13 + .48 * max(lit,0.)) * diffuse);
  sheet = mix(sheet, deep, (.15 + .53 * max(-lit,0.)) * exp(-depth/.078));
  float rimWidth = .001 + .0015 * frost;
  float rim = exp(-abs(d) / (width + rimWidth)) * rimWidth / (rimWidth + ray.blur);
  float bounce = exp(-abs(d + bevel * .58) / (.003 + .014 * frost + ray.blur));
  float highlight = (.56 + .4 * lit) * (.48 + .52 * reflection);
  // 内缘聚光随表面转向扩散，前景覆盖时只留下模糊的色晕。
  float band = (d + .042 + .06 * reflection) / (.022 + .064 * frost + .055 * reflection + ray.blur);
  float focus = exp(-band * band) * (.11 + .66 * reflection) * (.68 + .32 * lit);
  sheet = mix(sheet, mix(light,sky,.27), focus);
  float sheen = rim * (.52 + .48 * highlight) + bounce * highlight * (.72 - .47 * frost);
  sheet = mix(sheet,light,clamp(sheen,0.,.97));
  float opacity = cover * mix(1.,.12 + .39 * frost, transmission);
  opacity = mix(opacity,1., min(1.,rim * .93 + cover * bounce * .24));
  float shade = exp(-abs(d + .05 * lit) / (.046 + ray.blur + .072 * frost));
  float shadow = shade * (.41 + .31 * max(-lit,0.)) * (1. - cover * .45);
  if (refined) {
    // 倒角聚光落在边缘内侧，透射越强越明亮，磨砂度越大越分散。
    float fresnel = pow(1. - n.z, 2.);
    float spread = .006 + .021 * frost + ray.blur;
    float lens = (depth - bevel * (.9 + .42 * lit)) / spread;
    float caustic = exp(-lens*lens) * (.14 + .51 * transmission) * (.62 + .38 * reflection);
    sheet = mix(sheet,light,caustic * (.9 - .45 * frost) + fresnel * .37);
    // 把暗部推向背光一侧，向光面保留透射光。阴影宽度跟随前层散射。
    float penumbra = .044 + .054 * frost + ray.blur;
    float castShadow = exp(-abs(distanceToPane(p + lamp * .058,i)) / penumbra);
    shadow = castShadow * (.29 - .24 * lit) * (1. - .54 * cover);
    opacity = mix(opacity,1.,cover * (.14 + .62 * fresnel));
    ray.point += through.xy * cover * (.025 + .075 * edge) * transmission;
  }
  ray.point += through.xy * cover * (.15 + .17 * transmission);
  ray.blur += cover * (.002 + .135 * frost * frost);
  return Pane(sheet, opacity, shadow);
}

// 在有色阴影上合成玻璃，避免把高光直接累加到饱和白色。
vec3 composite(vec3 under, Pane pane) {
  return mix(mix(under, deep, pane.shadow), pane.color, pane.opacity);
}

// 使用全图像素坐标取噪声，避免瓦片重复或预览在多次绘制时闪动。
float grain(vec2 point) {
  vec3 v = fract(point.xyx * vec3(.1031,.1030,.0973));
  v += dot(v, v.yzx + 33.33);
  return fract((v.x + v.y) * v.z) - .5;
}

// 先追踪三层折射，再从远到近合成颜色；画布始终使用左上角作为像素原点。
void main() {
  vec2 pixel = origin + vec2(gl_FragCoord.x, -gl_FragCoord.y);
  float px = 1. / min(size.x,size.y);
  vec2 world = (pixel - size * vec2(.5,.54)) * vec2(px,-px);
  vec2 p = world - vec2((position-.5) * size.x * px + form.x*.14, motion.w*.105);
  float rotation = form.z * .65 + (size.y > size.x ? .4 : 0.);
  // 新构图为侧边留出平静区域，竖幅时给月相与拱门留足高度。
  if (composition >= 3) {
    rotation = form.x * (composition == 3 ? .48 : .22);
    if (size.y > size.x) {
      p.y += .12;
      if (composition == 4) rotation += .82;
    }
  }
  vec2 lamp = turn(sun,rotation);
  p = turn(p,rotation);
  if (motion.x < -.18) { p.x = -p.x; lamp.x = -lamp.x; }
  Ray ray = Ray(p,0.);
  Pane front = samplePane(ray,0,px,lamp);
  Pane center = samplePane(ray,1,px,lamp);
  Pane back = samplePane(ray,2,px,lamp);
  float intensity = .46 + dot(world, sun) * .68 + .34 * sin(4.1 * world.x + form.y * 3.);
  if (refined) intensity = .42 + .56 * dot(world,sun) + .24 * sin(3.6 * world.x + form.y * 3.);
  vec3 color = mix(deep,sky,smoothstep(-.4,1.,intensity));
  color = mix(color,light, .62 * smoothstep(.67,1.32,intensity));
  color = composite(composite(composite(color,back),center),front);
  color += grain(pixel) * (.005 + .015 * frost);
  result = vec4(color,1.);
}`;
