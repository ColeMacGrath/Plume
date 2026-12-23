#include <metal_stdlib>
#include <SwiftUI/SwiftUI_Metal.h>
using namespace metal;

/// A stable number between 0 and 1 for one part of one piece.
static float varied(float seed) {
    return fract(sin(seed * 12.9898 + 4.1414) * 4375.8547);
}

/// Draws the cloud of a removed pin in one pass.
///
/// `pieces` holds four numbers for each piece, from back to front: its center from the cloud's center, its radius, and its
/// turn, all but the turn in points. `scale` is how many pixels a point has.
///
/// A piece is six uneven round lobes. Its light comes from the upper left. The line around it is strong against the page and faint
/// against another piece, so pieces that still touch look like one cloud.
[[ stitchable ]] half4 puff(float2 position, half4 unused, float2 center, device const float *pieces, int count,
                            float opacity, float scale) {
    const float line = 0.9;
    const float2 light = float2(-0.5, -0.68);
    const float2 drop = float2(0, 2.5);
    float2 point = position - center;
    float4 paint = 0;
    float dark = 0;

    for (int index = 0; index + 3 < count; index += 4) {
        float2 middle = float2(pieces[index], pieces[index + 1]);
        float radius = pieces[index + 2];
        if (radius <= 0) { continue; }
        float2 offset = point - middle;
        float reach = length(offset);

        // The shadow of a small piece is as soft as the piece is wide.
        float soft = min(5.0, radius);
        dark = max(dark, 1 - smoothstep(radius * 0.9 - soft, radius * 0.9 + soft, length(offset - drop)));
        if (reach > 1.12 * radius + 2) { continue; }

        float turn = pieces[index + 3];
        float nearest = 1e4;
        float height = 0;
        float2 slope = 0;
        for (int lobe = 0; lobe < 6; lobe++) {
            float seed = index * 1.7 + lobe;
            // Uneven steps and sizes keep a piece from looking like a flower.
            float angle = turn + lobe * 1.2566 + 0.9 * (varied(seed) - 0.5);
            float size = lobe == 5 ? radius * 0.68 : radius * (0.26 + 0.32 * varied(seed + 31));
            float2 spot = lobe == 5 ? float2(0) : float2(cos(angle), 0.9 * sin(angle)) * (radius * 0.98 - size);
            float2 away = offset - spot;
            float gap = length(away) - size;
            nearest = min(nearest, gap);
            // The lobe that stands highest here decides which way the surface faces.
            float rise = size * size - dot(away, away);
            if (rise > height) {
                height = rise;
                slope = away / size;
            }
        }

        float body = saturate(0.5 - nearest * scale);
        float rim = saturate(0.5 - (nearest - line) * scale);
        if (rim <= 0) { continue; }
        // A piece is round as a whole, and each lobe is round on it.
        float2 facing = 0.8 * offset / radius + 0.2 * slope;
        float lit = saturate(0.74 + 0.42 * dot(facing, light) / length(light));
        float3 shade = mix(float3(0.70, 0.73, 0.79), float3(1), smoothstep(0.30, 0.72, lit));

        float edge = rim * mix(0.72, 0.42, paint.a);
        float3 ink = float3(0.17, 0.19, 0.24);
        paint = float4(ink * edge + paint.rgb * (1 - edge), edge + paint.a * (1 - edge));
        paint = float4(shade * body + paint.rgb * (1 - body), body + paint.a * (1 - body));
    }

    float below = 0.26 * dark * (1 - paint.a);
    return half4(half3(paint.rgb), half(paint.a + below)) * half(opacity);
}
