// ggicon27.metal: macOS 27.3 IconRendering stitchable shader backports for macOS 26.5-26.7.4.
// Verified against IconRendering.framework/Versions/A/Resources/default.metallib (26.6 25G72 vs 27.3 26C5047e).
// Function names and parameter signatures match 26.6 default.metallib identically so RenderBox binds them in place.
#include <metal_stdlib>
using namespace metal;

[[stitchable]] half4 glassHighlight(
    float2 position,
    float height,
    float inset,
    float spread,
    float bias_amount,
    float curvature,
    float2 light_dir,
    half4 color,
    float sdfScale,
    float sdfZero,
    texture2d<half, access::sample> t)
{
    constexpr sampler s(coord::pixel, address::clamp_to_edge, filter::linear);
    half4 sample = t.sample(s, position);
    float d_f = (sdfZero - float(sample.x)) * sdfScale - inset;
    half d = half(d_f);
    half2 grad = half2(1.0h) - sample.yz * 2.0h;

    half t_dist = half(saturate(d_f / height));
    half fw = clamp(fwidth(d), half(0.0009765625h), half(2.0h)) * half(0.6665039h);
    // 27.3: attenuate curvature smoothly for small heights.
    half h_s = clamp((half(height) - 1.0h) * 0.5h, 0.0h, 1.0h);
    half eff_curv = half(curvature) * (h_s * h_s * (3.0h - 2.0h * h_s));
    half falloff = mix(1.0h, 1.0h - t_dist, eff_curv);

    half edge_hi = half(saturate((height - d_f) / float(fw) + 0.5f));
    half edge_lo = saturate(d / fw + 0.5h);
    half edge = edge_lo * edge_hi;

    // 27.3: apply falloff into v before computing the bias denominator.
    half ndotl = dot(half2(light_dir), grad);
    float dir = saturate((float(ndotl) - spread) / float(max(1.0h - half(spread), half(0.0009765625h))));
    half v = half(dir * float(falloff));
    half denom = max(half(1.0f + (1.0f - float(v)) * bias_amount), half(0.0009765625h));
    half k = (edge * v) / denom;
    return color * k;
}

[[stitchable]] half4 simplifiedShapeAwareGradientMask(
    float2 position,
    float borderWidth,
    float2 lowerRange,
    float2 upperRange,
    float sdfScale,
    float sdfZero,
    float4 bounds,
    texture2d<half, access::sample> t)
{
    constexpr sampler s(coord::pixel, address::clamp_to_edge, filter::linear);
    half4 sample = t.sample(s, position);
    half d = half((sdfZero - float(sample.x)) * sdfScale);
    half t_b = half(saturate(float(d) / borderWidth));
    half ty = half(saturate((position.y - bounds.y) / bounds.w));
    half lo = mix(half(lowerRange.y), half(lowerRange.x), ty);
    half hi = mix(half(upperRange.y), half(upperRange.x), ty);
    half m = clamp(mix(hi, lo, t_b), 0.0h, 1.0h);
    half sm = m * m * (3.0h - 2.0h * m);
    // 27.3: replace fwidth antialiasing with linear 1 px ramp.
    half edge = saturate(d + 1.0h);
    half out = mix(1.0h, sm, edge);
    return half4(out);
}
