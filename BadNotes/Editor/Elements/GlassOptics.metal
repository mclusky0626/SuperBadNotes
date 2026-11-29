#include <metal_stdlib>
#include <SwiftUI/SwiftUI_Metal.h>
using namespace metal;

static float coverageAt(SwiftUI::Layer mask, float2 p, float2 size) {
    return any(p < 0) || any(p >= size) ? 0.0f : float(mask.sample(p).a);
}

// The alpha gradient of the actual glyph or pen silhouette gives the rim normal.
// Sample red and blue on opposite sides of the green ray in page space.
[[ stitchable ]] half4 glassRim(float2 p, SwiftUI::Layer mask, texture2d<half> paper,
                               float4 uvMap, float2 size, float dispersion, float bend, float radius) {
    half coverage = mask.sample(p).a;
    if (coverage == 0) return half4(0);
    float2 normal = 0;
    for (int i = 1; i <= 3; ++i) {
        float r = radius * float(i) / 3;
        normal += float2(coverageAt(mask, p + float2(r,0), size) - coverageAt(mask, p - float2(r,0), size),
                         coverageAt(mask, p + float2(0,r), size) - coverageAt(mask, p - float2(0,r), size));
    }
    float edge = saturate(length(normal) / 3);
    if (edge < 0.01) return half4(0);
    float2 ray = normalize(normal) * edge;
    float2 uv = (uvMap.xy + p) / uvMap.zw;
    float2 step = ray / uvMap.zw;
    constexpr sampler linearSampler(coord::normalized, address::clamp_to_edge, filter::linear);
    float shift = bend * radius * 2.4;
    float spread = dispersion * radius * 1.4;
    half3 rgb = half3(paper.sample(linearSampler, uv + step*(shift+spread)).r,
                      paper.sample(linearSampler, uv + step*shift).g,
                      paper.sample(linearSampler, uv + step*(shift-spread)).b);
    half alpha = coverage * half(edge * min(1.0f, 2 * max(bend, dispersion)) * 0.87);
    return half4(rgb * alpha, alpha);
}

// The native glass remains underneath. Re-sample the page only where a moving
// meniscus or the pressure wave left by a finger bends the underlying lines.
[[ stitchable ]] half4 memoLiquid(float2 p, SwiftUI::Layer mask, texture2d<half> paper,
                                  float4 page, float4 memo, float4 axes, float4 inverseAxes, float2 inverseOffset, float2 bulk, float4 wake,
                                  float bend, float dispersion) {
    half coverage = mask.sample(p).a;
    if (coverage == 0) return half4(0);
    float2 local = float2x2(inverseAxes.xy, inverseAxes.zw) * (p + memo.xy) + inverseOffset;
    float2 size = max(memo.zw, float2(1));
    float2 n = (2 * local / size) - 1;
    float2 side = smoothstep(float2(0.18), float2(1.08), abs(n));
    float2 load = bulk * sign(n);
    // On the downhill side a wide curved lens builds up. Opposite it the film thins.
    float2 lens = sign(n) * side * max(float2(0), load);
    // Curved ends of a pool bend even lines parallel to the direction of flow.
    lens += 0.7 * n * abs(lens.yx);
    float radius = clamp(min(size.x, size.y) * 0.20, 16.0f, 58.0f);
    float2 q = (local - wake.xy) / radius;
    float envelope = exp(-dot(q,q) * 1.35);
    // Slope of a dipole height field: positive ahead of the finger, negative behind.
    float2 ripple = envelope * (wake.zw - 2.7 * q * dot(q, wake.zw));
    float2 slope = lens + ripple;
    float magnitude = min(length(slope), 1.4f);
    if (magnitude < 0.008) return half4(0);
    float2x2 basis(axes.xy, axes.zw);
    float2 uv = (page.xy + basis * local) / page.zw;
    float2 ray = (basis * slope) * min(radius, 32.0f) / page.zw;
    constexpr sampler samplePage(coord::normalized, address::clamp_to_edge, filter::linear);
    float2 green = uv + ray * bend * 1.5;
    float2 spread = ray * dispersion * 0.14;
    half3 rgb = half3(paper.sample(samplePage, green + spread).r,
                      paper.sample(samplePage, green).g,
                      paper.sample(samplePage, green - spread).b);
    float facing = dot(slope, float2(-0.6,-0.8));
    rgb *= half(1 - 0.19 * saturate(-facing));
    rgb += half(0.22 * saturate(facing));
    half alpha = coverage * half(min(0.75f, magnitude * max(bend, dispersion) * 1.6));
    return half4(rgb * alpha, alpha);
}
