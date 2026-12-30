#include <metal_stdlib>
using namespace metal;

// Draws the feather game as a lit scene. Solids come from FlockMesh, and every surface is worked out here, so there are
// no pictures to load. FlockScene, FlockInstance and FlockCorner have the same rows as their Swift versions.

struct FlockScene {
    float4x4 matrix;
    float4 eye;     // the camera, and the time for the wind
    float4 sun;     // the direction to the sun, and 1 for a dark appearance
    float4 look;    // how far the path has moved, and 1 for Increase Contrast
};

struct FlockInstance {
    float4 place;
    float4 pose;
    float4 tint;
};

struct FlockCorner {
    float4 place;
    float4 facing;
};

struct SolidPoint {
    float4 position [[position]];
    float3 world;
    float3 local;
    float3 facing;
    float shade;
    float paint [[flat]];
    float hurt [[flat]];
    float3 tint [[flat]];
};

static float3 linear(float3 color) { return pow(color, 2.2); }

static float3 rgb(uint value) {
    return linear(float3((value >> 16) & 255, (value >> 8) & 255, value & 255) / 255.0);
}

// Turns a corner of a solid into a place in the scene. The same for the picture and the shadow.
static float3 placed(float3 p, FlockInstance item, float shift) {
    p *= item.place.w;
    p.y *= 1.0 + item.pose.z;
    p.xz *= 1.0 - item.pose.z * 0.6;
    float c = cos(item.pose.x), s = sin(item.pose.x);
    p = float3(c * p.x - s * p.z, p.y, s * p.x + c * p.z);
    p.x += p.y * item.pose.y;
    return p + item.place.xyz + float3(0.0, 0.0, shift);
}

// MARK: Shadow. A map from above holds the height of the highest thing between each place and the sun.

constant float3 shadowSpan = float3(3.2, 15.5, 2.0);

static float2 shadowPlace(float3 world, float3 sun) {
    float2 ground = world.xz - sun.xz * (world.y / sun.y);
    return float2(ground.x + 1.6, ground.y + 1.5) / shadowSpan.xy;
}

vertex float4 flockShadowVertex(uint id [[vertex_id]], uint instance [[instance_id]],
                                constant FlockScene &scene [[buffer(0)]],
                                device const FlockCorner *corners [[buffer(1)]],
                                device const FlockInstance *items [[buffer(2)]],
                                constant float &shift [[buffer(3)]]) {
    float3 world = placed(corners[id].place.xyz, items[instance], shift);
    float2 place = shadowPlace(world, scene.sun.xyz) * 2.0 - 1.0;
    return float4(place, saturate(1.0 - max(world.y, 0.0) / shadowSpan.z), 1.0);
}

static float sunlight(float3 world, float3 sun, depth2d<float> shadow) {
    float2 place = shadowPlace(world, sun);
    if (any(place < 0.0) || any(place > 1.0)) { return 1.0; }
    place.y = 1.0 - place.y;
    constexpr sampler near(filter::nearest, address::clamp_to_edge);
    float2 size = float2(shadow.get_width(), shadow.get_height());
    float light = 0.0;
    // Nine soft steps. The simulator can't compare in the sampler, so this does it for every device.
    for (int y = -1; y <= 1; y++) {
        for (int x = -1; x <= 1; x++) {
            float height = (1.0 - shadow.sample(near, place + float2(x, y) * 1.1 / size)) * shadowSpan.z;
            light += height <= max(world.y, 0.0) + 0.03 ? 1.0 : 0.0;
        }
    }
    return light / 9.0;
}

// MARK: Surfaces

static float hash(float2 p) {
    float3 q = fract(float3(p.xyx) * 0.1031);
    q += dot(q, q.yzx + 33.33);
    return fract((q.x + q.y) * q.z);
}

// Smooth noise that repeats along the path, so the ground can slide forever.
static float noise(float2 p, float repeat) {
    float2 cell = floor(p), f = p - cell;
    f = f * f * (3.0 - 2.0 * f);
    float y0 = fmod(cell.y + repeat * 8.0, repeat), y1 = fmod(cell.y + 1.0 + repeat * 8.0, repeat);
    return mix(mix(hash(float2(cell.x, y0)), hash(float2(cell.x + 1.0, y0)), f.x),
               mix(hash(float2(cell.x, y1)), hash(float2(cell.x + 1.0, y1)), f.x), f.y);
}

static float3 plume(float v) {
    float3 color = v < 0.45 ? mix(rgb(0x1f7dff), rgb(0x7a3cff), v / 0.45)
                            : mix(rgb(0x7a3cff), rgb(0xf04fb6), (v - 0.45) / 0.4);
    return mix(color, mix(rgb(0xff3d78), rgb(0xffa73a), saturate((v - 0.72) * 4.5)), smoothstep(0.69, 0.73, v));
}

vertex SolidPoint flockSolidVertex(uint id [[vertex_id]], uint instance [[instance_id]],
                                   constant FlockScene &scene [[buffer(0)]],
                                   device const FlockCorner *corners [[buffer(1)]],
                                   device const FlockInstance *items [[buffer(2)]],
                                   constant float &shift [[buffer(3)]]) {
    FlockCorner corner = corners[id];
    FlockInstance item = items[instance];
    float3 world = placed(corner.place.xyz, item, shift);
    SolidPoint out;
    out.paint = corner.place.w;
    if (int(out.paint + 0.5) == 6) {
        // Wind that is stronger at the tips.
        float gust = sin(scene.eye.w * 1.6 + item.place.x * 1.3 + item.place.z * 1.57);
        world.x += gust * 0.07 * corner.place.y * corner.place.y * item.place.w;
    }
    out.position = scene.matrix * float4(world, 1.0);
    out.world = world;
    out.local = corner.place.xyz;
    float c = cos(item.pose.x), s = sin(item.pose.x);
    float3 n = corner.facing.xyz;
    out.facing = float3(c * n.x - s * n.z, n.y, s * n.x + c * n.z);
    out.shade = corner.facing.w;
    out.hurt = item.pose.w;
    out.tint = item.tint.rgb;
    return out;
}

fragment float4 flockSolidFragment(SolidPoint in [[stage_in]],
                                   constant FlockScene &scene [[buffer(0)]],
                                   depth2d<float> shadow [[texture(0)]]) {
    bool dark = scene.sun.w > 0.5;
    bool contrast = scene.look.y > 0.5;
    float3 sun = scene.sun.xyz;
    float3 world = in.world;
    float3 view = normalize(scene.eye.xyz - world);
    float3 n = normalize(in.facing);
    int paint = int(in.paint + 0.5);
    // Blades have two sides. Everything else already faces outward.
    if (paint == 6 && dot(n, view) < 0.0) { n = -n; }

    float along = world.z + scene.look.x;
    float gloss = 0.0, power = 40.0, wrap = 0.25, occlusion = 1.0;
    float3 color;
    switch (paint) {
    case 0:
        color = linear(in.tint) * mix(0.72, 1.12, saturate(in.local.y));
        gloss = 0.75; power = 60.0;
        occlusion = mix(0.45, 1.0, smoothstep(0.0, 0.4, in.local.y));
        break;
    case 1: color = float3(0.95); gloss = 0.6; power = 90.0; break;
    case 2: color = rgb(0x0b1b21); gloss = 0.9; power = 90.0; break;
    case 3: color = linear(in.tint) * in.shade; gloss = 0.28; power = 30.0; break;
    case 4: {
        float grain = noise(float2(world.x * 24.0, along * 24.0), 96.0);
        color = mix(rgb(0x8d9191), rgb(0xb4b7b5), grain) * linear(max(in.tint, 0.85));
        break;
    }
    case 5: {
        float v = in.shade;
        color = plume(v);
        // Fine barbs that rise from the shaft, and the shaft itself.
        float barb = sin((in.local.y * 1.0 - abs(in.local.x - 0.10 * v * v) * 1.3) * 95.0);
        color *= 0.90 + 0.10 * barb;
        float shaft = 1.0 - smoothstep(0.008, 0.020, abs(in.local.x - 0.10 * v * v));
        color = mix(color, float3(1.0), shaft * 0.5 * step(v, 0.86));
        gloss = 0.3; power = 26.0; wrap = 0.4;
        occlusion = mix(0.5, 1.0, smoothstep(0.1, 0.6, in.local.y));
        break;
    }
    case 6:
        color = mix(rgb(0x2c6b2f), rgb(0x9ccb4a), in.shade) * mix(0.75, 1.2, in.tint.x);
        wrap = 0.6; occlusion = mix(0.25, 1.0, in.shade);
        break;
    case 7: color = rgb(0xfff3dc) * (0.94 + 0.06 * noise(in.local.xy * 40.0, 64.0)); break;
    case 8: color = rgb(0xffb02e); gloss = 0.3; break;
    case 9: {
        // Worn concrete with a joint every two units.
        float2 p = float2(world.x, along);
        float grain = 0.5 * noise(p * 4.0, 16.0) + 0.3 * noise(p * 16.0, 64.0) + 0.2 * noise(p * 64.0, 256.0);
        color = mix(rgb(0xa9a59d), rgb(0xcfcbc2), contrast ? 0.8 : grain);
        float joint = abs(fract(along * 0.5) - 0.5) * 2.0;
        color *= 1.0 - 0.28 * (1.0 - smoothstep(0.004, 0.014, joint));
        occlusion = 1.0 - 0.35 * smoothstep(0.93, 1.04, abs(world.x));
        break;
    }
    default: {
        float2 p = float2(world.x, along);
        float patch = 0.6 * noise(p * 2.0, 8.0) + 0.4 * noise(p * 10.0, 40.0);
        color = mix(rgb(0x2a4423), rgb(0x557a35), patch);
        occlusion = mix(0.45, 1.0, smoothstep(1.1, 1.7, abs(world.x)));
        break;
    }
    }

    float light = sunlight(world + n * 0.02, sun, shadow);
    float facing = saturate((dot(n, sun) + wrap) / (1.0 + wrap));
    float3 sunColor = dark ? float3(0.50, 0.60, 0.95) * 0.85 : float3(1.0, 0.93, 0.80) * 1.12;
    float3 skyColor = dark ? float3(0.13, 0.17, 0.29) : float3(0.40, 0.47, 0.58);
    float3 earthColor = dark ? float3(0.05, 0.06, 0.08) : float3(0.22, 0.20, 0.16);
    float3 lit = color * (sunColor * facing * light + mix(earthColor, skyColor, n.y * 0.5 + 0.5) * occlusion);
    float3 middle = normalize(sun + view);
    lit += sunColor * gloss * pow(saturate(dot(n, middle)), power) * light;
    // The sky at grazing angles rounds every body.
    float rim = pow(1.0 - saturate(dot(n, view)), 3.0);
    if (paint < 9 && paint != 6) { lit += (contrast ? -0.5 * lit : skyColor * 0.55) * rim * occlusion; }
    lit = mix(lit, float3(1.0, 0.93, 0.85), saturate(in.hurt) * 0.65);

    float3 mist = dark ? rgb(0x18222c) : rgb(0xcfe0e4);
    float far = smoothstep(9.0, 15.0, world.z);
    return float4(pow(saturate(mix(lit, mist, far)), 1.0 / 2.2), 1.0);
}

// MARK: Numbers and bars

struct NumberPoint {
    float4 position [[position]];
    float2 place;
    float digit [[flat]];
    float fade [[flat]];
    float3 tint [[flat]];
};

vertex NumberPoint flockNumberVertex(uint id [[vertex_id]], uint instance [[instance_id]],
                                     constant FlockScene &scene [[buffer(0)]],
                                     device const FlockInstance *items [[buffer(2)]]) {
    FlockInstance item = items[instance];
    float2 corner = float2(id & 1, id >> 1);
    float2 offset = (corner * 2.0 - 1.0) * item.place.w * float2(0.75 * item.pose.z, 1.0);
    float3 up = float3(0.0, cos(item.pose.y), sin(item.pose.y));
    float3 world = item.place.xyz + float3(offset.x, 0.0, 0.0) + up * offset.y;
    NumberPoint out;
    out.position = scene.matrix * float4(world, 1.0);
    out.place = float2(corner.x, 1.0 - corner.y);
    out.digit = item.pose.x;
    out.fade = 1.0 - smoothstep(9.0, 13.0, world.z);
    out.tint = item.tint.rgb;
    return out;
}

fragment float4 flockNumberFragment(NumberPoint in [[stage_in]], texture2d<float> digits [[texture(0)]]) {
    if (in.digit < -0.5) { return float4(in.tint, 1.0) * in.fade; }
    constexpr sampler smooth(filter::linear, mip_filter::linear, address::clamp_to_edge);
    float2 cell = float2(1.0 / 12.0, 1.0);
    // Stays inside its own cell, so a neighbor never shows at the edge.
    auto ink = [&](float2 offset) {
        float2 p = in.place + offset;
        float2 kept = clamp(p, float2(0.02), float2(0.98));
        float inside = all(abs(p - 0.5) <= 0.5) ? 1.0 : 0.0;
        return digits.sample(smooth, float2((in.digit + kept.x) * cell.x, kept.y)).r * inside;
    };
    float fill = smoothstep(0.35, 0.65, ink(0.0));
    float line = fill;
    for (int step = 0; step < 12; step++) {
        float turn = float(step) * 0.5236;
        line = max(line, smoothstep(0.35, 0.65, ink(float2(cos(turn) / 0.75, sin(turn)) * 0.055)));
    }
    return float4(mix(float3(0.043, 0.106, 0.129), float3(1.0), fill) * line, line) * in.fade;
}

// MARK: The glowing drops that the flock writes

struct GlowPoint {
    float4 position [[position]];
    float2 place;
    float3 tint [[flat]];
};

vertex GlowPoint flockGlowVertex(uint id [[vertex_id]], uint instance [[instance_id]],
                                 constant FlockScene &scene [[buffer(0)]],
                                 device const FlockInstance *items [[buffer(2)]]) {
    FlockInstance item = items[instance];
    float2 corner = float2(id & 1, id >> 1) * 2.0 - 1.0;
    float3 world = item.place.xyz + float3(corner.x * item.place.w * 2.2, 0.0, corner.y * item.pose.x);
    GlowPoint out;
    out.position = scene.matrix * float4(world, 1.0);
    out.place = corner;
    out.tint = item.tint.rgb;
    return out;
}

fragment float4 flockGlowFragment(GlowPoint in [[stage_in]]) {
    // Bright at the front and fading behind.
    float tail = saturate(in.place.y * 0.5 + 0.5);
    float width = mix(0.2, 0.62, tail);
    float body = exp(-pow(in.place.x / width, 2.0) * 2.0) * tail * smoothstep(1.0, 0.8, in.place.y);
    float core = exp(-pow(in.place.x / (width * 0.45), 2.0) * 2.0) * tail * smoothstep(1.0, 0.85, in.place.y);
    // Half added light and half paint, so it glows on dark ground and still shows on bright stone.
    return float4(in.tint * body + 0.32 * core * core, body);
}
