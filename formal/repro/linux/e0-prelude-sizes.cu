// Prints sizeof/alignof of the CUDA prelude's half vector types, host and device.
#include "slang-cuda-prelude.h"
#include <cstdio>
__global__ void k(unsigned* o)
{
    o[0] = sizeof(__half3); o[1] = alignof(__half3);
    o[2] = sizeof(__half4); o[3] = alignof(__half4);
    struct S { __half4 a; float b; };
    struct T { __half3 a; __half b; };
    o[4] = sizeof(S); o[5] = alignof(S); o[6] = sizeof(T); o[7] = alignof(T); o[8] = offsetof(T, b);
}
int main()
{
    printf("host:   sizeof(__half3)=%zu alignof(__half3)=%zu sizeof(__half4)=%zu alignof(__half4)=%zu\n",
        sizeof(__half3), alignof(__half3), sizeof(__half4), alignof(__half4));
    unsigned* d; unsigned h[9];
    cudaMalloc(&d, sizeof(h));
    k<<<1, 1>>>(d);
    cudaMemcpy(h, d, sizeof(h), cudaMemcpyDeviceToHost);
    printf("device: sizeof(__half3)=%u alignof(__half3)=%u sizeof(__half4)=%u alignof(__half4)=%u\n", h[0], h[1], h[2], h[3]);
    printf("device: S{__half4 a; float b;} size %u align %u; T{__half3 a; __half b;} size %u align %u offsetof(b) %u\n", h[4], h[5], h[6], h[7], h[8]);
    return 0;
}
