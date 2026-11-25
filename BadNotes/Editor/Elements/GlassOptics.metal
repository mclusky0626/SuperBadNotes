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
