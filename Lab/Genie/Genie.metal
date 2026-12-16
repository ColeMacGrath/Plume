#include <metal_stdlib>
#include <SwiftUI/SwiftUI_Metal.h>
using namespace metal;

/// How far the sides have moved from the window's edges to the icon at one height, from 0 to 1.
///
/// A bend of 0 is a straight funnel, 1 is the approved curve and 2 is the sharpest one.
static float narrowing(float y, float neck, float bend) {
    float u = saturate(y / neck);
    float curve = u * u * (3 - 2 * u);
    return bend < 1 ? mix(u, curve, bend) : mix(curve, curve * curve * (3 - 2 * curve), bend - 1);
}

/// The left and right edge of the sheet at one height.
static float2 sides(float y, float width, float neck, float pull, float2 icon, float bend) {
    return mix(float2(0, width), icon, pull * narrowing(y, neck, bend));
}

/// How much of a blurred shape is on this side of its edge, from 0 to 1. Close to a Gaussian with the given radius.
static float2 blurred(float2 distance, float radius) {
    // Limited, because `tanh` overflows on the GPU for large numbers, and far from the edge it's 1 anyway.
    return 0.5 + 0.5 * tanh(clamp(0.85 * distance / radius, -8.0, 8.0));
}

/// Draws a page as a sheet that comes out of an icon, with its shadow.
///
/// `edges` is the top, the bottom, the height where the sides reach the icon, and how strongly they are pulled toward it.
/// `icon` is the left and right edge of the narrow end. `scale` is how many pixels a point has.
///
/// Everything happens in one pass: the edges and the shadow are calculated, not blurred afterwards.
[[ stitchable ]] half4 genie(float2 position, SwiftUI::Layer layer, float2 size, float4 edges, float2 icon, float bend,
                             float shadow, float opacity, float scale) {
    float top = edges.x, bottom = edges.y, neck = edges.z, pull = edges.w;

    // The shadow is 24 points lower than the sheet, and soft over 18.
    float lower = position.y - 24;
    float2 cast = sides(clamp(lower, top, bottom), size.x, neck, pull, icon, bend);
    float2 across = blurred(float2(position.x - cast.x, cast.y - position.x), 18);
    float2 along = blurred(float2(lower - top, bottom - lower), 18);
    float dark = shadow * saturate(across.x + across.y - 1) * saturate(along.x + along.y - 1);

    // The sides are slanted, so their distance is measured at a right angle to them.
    float pixel = 1 / scale;
    float2 here = sides(position.y, size.x, neck, pull, icon, bend);
    float2 slope = (sides(position.y + pixel, size.x, neck, pull, icon, bend) - here) * scale;
    float2 inside = float2(position.x - here.x, here.y - position.x) / sqrt(1 + slope * slope);
    float nearest = min(min(inside.x, inside.y), min(position.y - top, bottom - position.y));
    float cover = saturate(nearest * scale + 0.5);
    if (cover <= 0 || bottom <= top || here.y <= here.x) {
        return half4(0, 0, 0, half(dark * opacity));
    }

    // Where the page is shrunk, one pixel shows several of the picture's, so several are read and averaged.
    float height = max(bottom - top, 1e-4);
    float2 shrink = size / max(float2(here.y - here.x, height), 1.0);
    int2 reads = clamp(int2(ceil(shrink - 0.25)), 1, 6);
    half4 color = 0;
    for (int row = 0; row < reads.y; row++) {
        float y = position.y + ((row + 0.5) / reads.y - 0.5) * pixel;
        float2 edge = sides(y, size.x, neck, pull, icon, bend);
        float width = max(edge.y - edge.x, 1e-4);
        for (int column = 0; column < reads.x; column++) {
            float x = position.x + ((column + 0.5) / reads.x - 0.5) * pixel;
            float2 source = float2((x - edge.x) / width, (y - top) / height) * size;
            color += layer.sample(clamp(source, 0.5 * pixel, size - 0.5 * pixel));
        }
    }
    color *= half(cover) / (reads.x * reads.y);
    color.a += half(dark) * (1 - color.a);
    return color * half(opacity);
}
