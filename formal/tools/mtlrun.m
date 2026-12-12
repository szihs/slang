// Minimal Metal compute runner: compiles MSL source at run time with
// newLibraryWithSource and dispatches one 1x1x1 threadgroup.
// Usage: mtlrun <file.metal> <entry> <fast|safe> <spec>
// spec file lines: "buf <index> <nwords> [w0 w1 ...]" (words are 32-bit ints, decimal);
// every buffer is printed after the dispatch as signed int32 words.
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#include <stdio.h>
#include <stdlib.h>

int main(int argc, char** argv)
{
    @autoreleasepool
    {
        if (argc < 5)
        {
            fprintf(stderr, "usage\n");
            return 2;
        }
        NSString* src = [NSString stringWithContentsOfFile:@(argv[1]) encoding:NSUTF8StringEncoding error:nil];
        id<MTLDevice> dev = MTLCreateSystemDefaultDevice();
        MTLCompileOptions* opts = [MTLCompileOptions new];
        opts.languageVersion = MTLLanguageVersion3_1;
        if (strcmp(argv[3], "safe") == 0)
        {
            if (@available(macOS 15.0, *))
                opts.mathMode = MTLMathModeSafe;
            else
                opts.fastMathEnabled = NO;
        }
        NSError* err = nil;
        id<MTLLibrary> lib = [dev newLibraryWithSource:src options:opts error:&err];
        if (!lib)
        {
            fprintf(stderr, "compile error: %s\n", [[err description] UTF8String]);
            return 1;
        }
        id<MTLFunction> fn = [lib newFunctionWithName:@(argv[2])];
        if (!fn)
        {
            fprintf(stderr, "no function\n");
            return 1;
        }
        id<MTLComputePipelineState> pso = [dev newComputePipelineStateWithFunction:fn error:&err];
        if (!pso)
        {
            fprintf(stderr, "pso error: %s\n", [[err description] UTF8String]);
            return 1;
        }
        FILE* f = fopen(argv[4], "r");
        int idx[16];
        id<MTLBuffer> bufs[16];
        int n = 0;
        char tag[16];
        while (fscanf(f, "%15s", tag) == 1)
        {
            int bi, nw;
            fscanf(f, "%d %d", &bi, &nw);
            id<MTLBuffer> b = [dev newBufferWithLength:(nw < 1 ? 4 : nw) * 4 options:MTLResourceStorageModeShared];
            int32_t* p = (int32_t*)b.contents;
            for (int i = 0; i < nw; i++)
                p[i] = 0;
            char line[1 << 16];
            if (fgets(line, sizeof(line), f))
            {
                char* s = line;
                for (int i = 0; i < nw; i++)
                {
                    char* e;
                    long long v = strtoll(s, &e, 0);
                    if (e == s)
                        break;
                    p[i] = (int32_t)v;
                    s = e;
                }
            }
            idx[n] = bi;
            bufs[n++] = b;
        }
        fclose(f);
        id<MTLCommandQueue> q = [dev newCommandQueue];
        id<MTLCommandBuffer> cb = [q commandBuffer];
        id<MTLComputeCommandEncoder> enc = [cb computeCommandEncoder];
        [enc setComputePipelineState:pso];
        for (int i = 0; i < n; i++)
            [enc setBuffer:bufs[i] offset:0 atIndex:idx[i]];
        [enc dispatchThreadgroups:MTLSizeMake(1, 1, 1) threadsPerThreadgroup:MTLSizeMake(1, 1, 1)];
        [enc endEncoding];
        [cb commit];
        [cb waitUntilCompleted];
        if (cb.error)
            fprintf(stderr, "cb error: %s\n", [[cb.error description] UTF8String]);
        for (int i = 0; i < n; i++)
        {
            int32_t* p = (int32_t*)bufs[i].contents;
            int nw = (int)(bufs[i].length / 4);
            printf("buffer(%d):", idx[i]);
            for (int j = 0; j < nw; j++)
                printf(" %d", p[j]);
            printf("\n");
        }
        printf("device: %s\n", [[dev name] UTF8String]);
    }
    return 0;
}
