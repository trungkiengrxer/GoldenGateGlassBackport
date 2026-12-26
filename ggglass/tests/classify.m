// Classify.h (CPU, what GGGlass binds at buffer 29) against the shader's own scan (kernel test_sig_hint) over random faces:
// exact recipes, faces interpolated from identity, noisy ones and unrelated ones. A recipe changed on one side only fails here.
// Run by run-tests.sh: classify <path to glass26_replica.metal>
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#include "../Sources/GGGlass/Classify.h"

static float rnd(void) { return (float)drand48(); }

int main(int argc, char **argv) {
    @autoreleasepool {
        enum { N = 100000, U = 272, SIGS = sizeof kGGSigs26 / sizeof *kGGSigs26 };
        id<MTLDevice> dev = MTLCreateSystemDefaultDevice();
        NSError *e = nil;
        NSString *src = [NSString stringWithContentsOfFile:@(argc > 1 ? argv[1] : "") encoding:NSUTF8StringEncoding error:&e];
        id<MTLLibrary> lib = src ? [dev newLibraryWithSource:src options:nil error:&e] : nil;
        id<MTLFunction> fn = [lib newFunctionWithName:@"test_sig_hint"];
        id<MTLComputePipelineState> pso = fn ? [dev newComputePipelineStateWithFunction:fn error:&e] : nil;
        if (!pso) { printf("FAIL recipe hint: cannot build test_sig_hint: %s\n", e.localizedDescription.UTF8String); return 1; }
        id<MTLBuffer> in = [dev newBufferWithLength:N * U options:MTLResourceStorageModeShared];
        id<MTLBuffer> out = [dev newBufferWithLength:N * 8 options:MTLResourceStorageModeShared];
        srand48(27);
        for (int n = 0; n < N; n++) {
            uint8_t *g = (uint8_t *)in.contents + n * U;
            memset(g, 0, U);
            int s = n % SIGS, kind = n / SIGS % 4;   // 0 exact, 1 interpolated, 2 interpolated with noise, 3 unrelated
            float B = kGGSigs26[s].black, W = kGGSigs26[s].white, S = kGGSigs26[s].sat, f = kGGSigs26[s].fill, a = kGGSigs26[s].alpha;
            if (kind == 3) { B = rnd(); W = rnd() * 1.2f; S = rnd() * 1.6f; f = rnd(); a = rnd() * 0.6f; }
            float t = kind == 1 || kind == 2 ? rnd() : 1, noise = kind == 2 ? 2e-3f : 0, blur = n % 7 ? rnd() * 4 : 0;
            if (n % 97 == 0) t = 1e-4f;   // first animation frame
            const float L[3] = {0.2126f, 0.7152f, 0.0722f};
            for (int i = 0; i < 12; i++) {
                float id = i % 5 == 0, m = i % 4 == 3 ? B * (1 - a) + f * a : ((W - B - S) * L[i % 4] + id * S) * (1 - a);
                _Float16 h = (_Float16)(id + (m - id) * t + (2 * rnd() - 1) * noise);
                memcpy(g + 80 + i * 2, &h, 2);
            }
            memcpy(g + 40, &blur, 4);
        }
        id<MTLCommandBuffer> cb = [[dev newCommandQueue] commandBuffer];
        id<MTLComputeCommandEncoder> enc = [cb computeCommandEncoder];
        [enc setComputePipelineState:pso];
        [enc setBuffer:in offset:0 atIndex:0];
        [enc setBuffer:out offset:0 atIndex:1];
        [enc dispatchThreads:MTLSizeMake(N, 1, 1) threadsPerThreadgroup:MTLSizeMake(64, 1, 1)];
        [enc endEncoding]; [cb commit]; [cb waitUntilCompleted];
        const float *o = out.contents;
        int bad = 0, exact = 0, between = 0, none = 0;
        double cpu = 0;
        for (int n = 0; n < N; n++) {
            CFAbsoluteTime t0 = CFAbsoluteTimeGetCurrent();
            GGHint h = ggClassify((const uint8_t *)in.contents + n * U);
            cpu += CFAbsoluteTimeGetCurrent() - t0;
            if (h.sig < 0) none++; else if (h.sig < 32) exact++; else between++;
            if (h.sig == (int)o[2 * n] && fabsf(h.t - o[2 * n + 1]) < 1e-4f) continue;
            if (bad++ < 5) printf("     face %d kind %d: CPU %d t %.5f, shader %d t %.5f\n", n, n / SIGS % 4, h.sig, h.t, (int)o[2 * n], o[2 * n + 1]);
        }
        BOOL covered = exact > N / 5 && between > N / 5 && none > N / 10;
        printf("%s recipe hint: CPU = shader on %d faces (%d exact, %d interpolated, %d none), %d differ, %.2f us each\n",
               bad || !covered ? "FAIL" : "OK ", N, exact, between, none, bad, cpu / N * 1e6);
        return bad || !covered;
    }
}
