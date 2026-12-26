#include <metal_stdlib>
using namespace metal;

struct VertexOut { float4 position [[position]]; float2 uv; };

vertex VertexOut arcveilVertex(uint i [[vertex_id]], constant float4 &rect [[buffer(0)]],
                               constant uint &turns [[buffer(1)]]) {
    float2 uv = float2(i & 1, i >> 1);
    float2 pos = rect.xy + uv * rect.zw;
    if (turns == 1) uv = float2(uv.y, 1 - uv.x);
    if (turns == 2) uv = 1 - uv;
    if (turns == 3) uv = float2(1 - uv.y, uv.x);
    return {float4(pos * float2(2,-2) + float2(-1,1), 0, 1), uv};
}

// Every row is a SIMD4<Float> on the CPU. Linear P3 is the compositor space.
struct Signal {
    float4 range;     // Y offset, Y scale, UV centre, UV scale
    float4 color;     // Kr, Kb, transfer, primaries
    float4 controls;  // saturation, brightness, contrast, sharpness
    float4 mode;      // EDR, CAS, quality, unused
};

float3 linearize(float3 rgb, float transfer) {
    rgb = max(rgb, 0.0);
    if (transfer == 1) { // ST 2084. 1.0 is 100 nits in the linear drawable.
        float3 v = pow(rgb, float3(32.0/2523.0));
        return 100.0 * pow(max(v - 3424.0/4096.0, 0.0) /
            max(2413.0/128.0 - (2392.0/128.0)*v, 0.0001), float3(16384.0/2610.0));
    }
    if (transfer == 2) { // BT.2100 scene linear [0,12], Core Animation applies the OOTF.
        return select((exp((rgb - 0.55991073)/0.17883277) + 0.28466892),
                      4.0*rgb*rgb, rgb <= 0.5);
    }
    if (transfer == 4) {
        return select(pow((rgb + 0.099) / 1.099, float3(1.0/0.45)), rgb / 4.5, rgb < 0.081);
    }
    return select(pow((rgb + 0.055)/1.055, float3(2.4)), rgb/12.92, rgb <= 0.04045);
}

constexpr sampler videoSampler(coord::normalized, address::clamp_to_edge, filter::linear);

fragment half4 arcveilFragment(VertexOut in [[stage_in]], texture2d<float> y [[texture(0)]],
                              texture2d<float> uv [[texture(1)]], constant Signal &s [[buffer(0)]]) {
    float2 p = in.uv;
    float l = y.sample(videoSampler,p).r;
    if (s.controls.w > 0.0) {
        float2 d = 1.0/float2(y.get_width(), y.get_height());
        float n = y.sample(videoSampler,p+float2(0,d.y)).r;
        float w = y.sample(videoSampler,p-float2(d.x,0)).r;
        float e = y.sample(videoSampler,p+float2(d.x,0)).r;
        float b = y.sample(videoSampler,p-float2(0,d.y)).r;
        float lo = min(l,min(min(n,b),min(w,e)));
        float hi = max(l,max(max(n,b),max(w,e)));
        float sum = n+w+e+b;
        if (s.mode.z > 0.0) {
            float4 corners = float4(y.sample(videoSampler,p+d).r, y.sample(videoSampler,p-d).r,
                y.sample(videoSampler,p+float2(d.x,-d.y)).r, y.sample(videoSampler,p+float2(-d.x,d.y)).r);
            lo = (lo + min(lo,min(min(corners.x,corners.y),min(corners.z,corners.w)))) * 0.5;
            hi = (hi + max(hi,max(max(corners.x,corners.y),max(corners.z,corners.w)))) * 0.5;
            if (s.mode.y == 0) sum = (sum*2.0 + dot(corners,float4(1))) / 3.0;
        }
        if (s.mode.y > 0.0) {
            float gain = sqrt(saturate(min(lo,1.0-hi)/max(hi,0.0001)));
            float weight = -gain*s.controls.w/(8.0 - 3.0*s.controls.w);
            l = (l + weight * sum)/(1.0+4.0*weight);
        } else {
            l += (l - 0.25*sum) * s.controls.w * 1.5;
        }
    }
    l = (l-s.range.x)*s.range.y;
    float2 chroma = (uv.sample(videoSampler,p).rg - s.range.z) * s.range.w * s.controls.x;
    float kr = s.color.x, kb = s.color.y;
    float red = l + (2.0-2.0*kr)*chroma.y;
    float blue = l + (2.0-2.0*kb)*chroma.x;
    float green = (l-kr*red-kb*blue)/(1.0-kr-kb);
    float3 video = saturate(((float3(red,green,blue)-0.5)*s.controls.z+0.5)*s.controls.y);
    float3 c = linearize(video, s.color.z);
    if (s.color.w == 2) { // BT.2020 to Display P3, D65
        c = float3x3(float3(1.343578,-0.065298,0.002822),
                     float3(-0.282180,1.075788,-0.019599),
                     float3(-0.061398,-0.010490,1.016777)) * c;
    } else if (s.color.w == 0) { // BT.709 to Display P3
        c = float3x3(float3(0.822462,0.033194,0.017083),
                     float3(0.177538,0.966806,0.072397),
                     float3(0.0,0.0,0.910520)) * c;
    }
    if (s.mode.x == 0 && (s.color.z == 1 || s.color.z == 2)) {
        // Preserve midtone ratios and roll bright detail into SDR. Only one
        // tone mapper runs. The EDR path uses the system's display metadata.
        if (s.color.z == 2) c *= 0.32 * pow(max(0.0001,dot(c,float3(.229,.692,.079))),0.2);
        float peak = max(max(c.r,c.g),c.b);
        if (peak > 0.6) c *= (1.0 - 0.16/(peak-0.2))/peak;
    }
    return half4(half3(max(c,0.0)), 1.0h);
}
