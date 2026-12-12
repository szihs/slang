// The same defect in a compute shader, by target (compile only):
//   slangc F53-printf-after-loop-shader.slang -target <t> -entry computeMain -stage compute
//   hlsl, cuda, cpp:  printf("sum %d\n");                    every argument dropped
//   glsl:             debugPrintfEXT("sum %d\n", _S1);       _S1 is the whole Tuple_0 struct
//   metal:            os_log_default.log("sum %d\n", _S1);   same
//   spirv-asm:        OpExtInst %void %39 DebugPrintf %41 %s correct
// Without the loop every target passes the value.
RWStructuredBuffer<int> gIn;
[numthreads(1, 1, 1)]
void computeMain()
{
    int s = 0;
    for (int i = 0; i < 4; i++)
        s += gIn[i];
    printf("sum %d\n", s);
}
