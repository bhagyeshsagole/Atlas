#include <metal_stdlib>
#include <SwiftUI/SwiftUI_Metal.h>
using namespace metal;

[[ stitchable ]] half4 atlasChalk(float2 p, SwiftUI::Layer layer, float2 size, float t, float ink) {
    float2 d = p - 0.5 * size;
    float sector = (atan2(d.y, d.x) + M_PI_F) * 12.0;
    float salt = fract(sin(floor(sector) * 13.45) * 4375.7);
    float radius = min(size.x, size.y) * 0.5 - 8.0 + (7.0 + 14.0 * salt) * t;
    float distance = length(float2((fract(sector) - 0.5) * 15.0, length(d) - radius));
    half alpha = half((1.0 - smoothstep(0.5, 1.8, distance)) * (1.0 - t) * salt);
    return half4(half3(ink) * alpha, alpha);
}
