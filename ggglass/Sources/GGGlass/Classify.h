// Recipe scan on the CPU, once per uniform binding: the C twin of classify_sig26 / interp_sig26 in
// glass-harness/shaders/glass26_replica.metal, which would otherwise run for every pixel. Same table (kSigs26, same order)
// and thresholds; ggglass/tests/classify.m compares the two over random faces. A change there must be made here too.
#pragma once
#include <math.h>
#include <stdint.h>
#include <string.h>

/// GGHint of the shader (buffer 29). sig: 0..18 exact recipe, 32 + s face interpolated toward recipe s (progress t),
/// -1 no recipe. blur and face are the inputs, copied so the shader can tell a stale hint.
typedef struct { int32_t sig; float t, blur, pad; uint16_t face[12]; } GGHint;

static const struct { float black, white, sat, fill, alpha; } kGGSigs26[] = {
    {0.5f, 0.95f, 1, 1, 0.35f},   {0.2f, 0.6f, 1, 0, 0.35f},    {0.2f, 0.95f, 1, 1, 0.1f},   {0.05f, 0.8f, 1, 1, 0.05f},
    {0.5f, 1.03f, 1, 1, 0.4f},    {0.8f, 0.97f, 1, 1, 0.25f},   {0.75f, 0.97f, 1.1f, 0, 0},  {0.5f, 1, 1, 0, 0},
    {0.2f, 0.6f, 1, 0, 0.4f},     {0.15f, 0.9f, 1.05f, 1, 0.1f}, {0.075f, 0.9f, 1.06f, 0, 0.1f}, {0.8f, 0.96f, 1, 0.96f, 0.04f},
    {0.15f, 0.3f, 1, 0, 0},       {0.075f, 1.15f, 1.06f, 0, 0}, {0.125f, 0.8f, 1.3f, 0, 0},  {0.16f, 1.05f, 1.3f, 0, 0},
    {0.2f, 1.1f, 1.6f, 0, 0},     {0.4f, 1.03f, 1.2f, 1, 0.2f}, {0.1f, 0.5f, 0.6f, 0, 0},
};

/// g: glass uniforms (after the SdfFragmentUniforms of the sdf variants); blur_radius at 40 and the 12 half face matrix at
/// 80 are at the same offsets in the _lpf and _lph layouts.
static GGHint ggClassify(const uint8_t *g) {
    GGHint h = {.sig = -1, .t = 1};
    memcpy(&h.blur, g + 40, 4);
    memcpy(h.face, g + 80, sizeof h.face);
    float f[12], cc = 0;
    for (int i = 0; i < 12; i++) {
        _Float16 v; memcpy(&v, h.face + i, 2);
        f[i] = (float)v;
        float c = f[i] - (i % 5 == 0);   // minus identity (3 rows of 4)
        cc += c * c;
    }
    int best = -1;
    float bestRes = 4e-3f, bestT = 0;
    for (int s = 0; s < (int)(sizeof kGGSigs26 / sizeof *kGGSigs26); s++) {
        const float L[3] = {0.2126f, 0.7152f, 0.0722f}, k = 1 - kGGSigs26[s].alpha, black = kGGSigs26[s].black, sat = kGGSigs26[s].sat;
        float r[12], off = 0, cd = 0, dd = 0, res = 0;
        for (int i = 0; i < 12; i++) {   // set_ycc_composite, rounded to half like the uniforms
            float m = i % 4 == 3 ? black * k + kGGSigs26[s].fill * kGGSigs26[s].alpha
                                 : ((kGGSigs26[s].white - black - sat) * L[i % 4] + (i % 5 == 0 ? sat : 0)) * k;
            r[i] = (float)(_Float16)m;
            off = fmaxf(off, fabsf(r[i] - f[i]));
        }
        if (off < 2e-3f) { h.sig = s; return h; }
        for (int i = 0; i < 12; i++) { float d = r[i] - (i % 5 == 0), c = f[i] - (i % 5 == 0); cd += c * d; dd += d * d; }
        float t = cd / dd;
        for (int i = 0; i < 12; i++) { float e = f[i] - (i % 5 == 0) - t * (r[i] - (i % 5 == 0)); res += e * e; }
        res = sqrtf(res);
        if (t > 0 && t < 1.01f && res < bestRes) { bestRes = res; best = s; bestT = fminf(t, 1); }
    }
    if (cc < 1e-5f && h.blur < 0.05f) { best = 4; bestT = 0; }   // first frame, near identity
    if (best >= 0) { h.sig = 32 + best; h.t = bestT; }
    return h;
}
