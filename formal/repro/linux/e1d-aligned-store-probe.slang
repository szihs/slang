// Probe copy of e1-aligned-store.slang: words 12..14 hold src[6], t.b after the add, and b read again from src.
// device pointer. dst starts filled with 0xAAAAAAAA (2863311530); each struct
// copy must leave the word after the struct (words 3, 7, 11, 15) untouched.
// CHECK lines hold the documented result.
//TEST:COMPARE_COMPUTE(targets=cuda, filecheck-buffer=CHECK):-output-using-type

struct S { half4 a; float b; }   // prelude/C++: size 12, align 4
struct T { half3 a; half b; }    // prelude/C++: size 12, align 4 (b at offset 8)

// src words: S = halves 1,2,3,4 then float 5.0; T = halves 1,2,3,(pad) then half 4.
//TEST_INPUT: set src = ubuffer(data=[1073757184 1140867584 1084227584 0 1073757184 16896 17408 0 0 0 0 0 0 0 0 0], stride=4);
uniform uint* src;
//TEST_INPUT: set dst = out ubuffer(data=[2863311530 2863311530 2863311530 2863311530 2863311530 2863311530 2863311530 2863311530 2863311530 2863311530 2863311530 2863311530 2863311530 2863311530 2863311530 2863311530], stride=4);
uniform uint* dst;

[numthreads(1, 1, 1)]
void computeMain()
{
    S s = loadAligned<16>((S*)src);
    s.b += 1.0f;
    storeAligned<16>((S*)dst, s);          // words 0..2, word 3 untouched
    T t = loadAligned<8>((T*)(src + 4));
    t.b += half(1.0);
    storeAligned<8>((T*)(dst + 4), t);     // words 4..6, word 7 untouched
    *((S*)(dst + 8)) = s;                  // plain store, words 8..10
    dst[12] = src[6]; dst[13] = uint(asuint16(t.b)); dst[14] = uint(asuint16(((T*)(src + 4))->b));
}
// CHECK: type: uint32_t
// CHECK-NEXT: 1073757184
// CHECK-NEXT: 1140867584
// CHECK-NEXT: 1086324736
// CHECK-NEXT: 2863311530
// CHECK-NEXT: 1073757184
// CHECK-NEXT: {{[0-9]+}}
// CHECK-NEXT: 17664
// CHECK-NEXT: 2863311530
// CHECK-NEXT: 1073757184
// CHECK-NEXT: 1140867584
// CHECK-NEXT: 1086324736
// CHECK-NEXT: 2863311530
// CHECK-NEXT: 1073757184
// CHECK-NEXT: {{[0-9]+}}
// CHECK-NEXT: 17664
// CHECK-NEXT: 2863311530
