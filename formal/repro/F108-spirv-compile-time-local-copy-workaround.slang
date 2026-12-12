// SPIR-V compile time: the same program with each helper copying `st` into a local and marked [noinline].
// Run:      time slangc F108-spirv-compile-time-local-copy-workaround.slang -target spirv -entry computeMain -stage compute -o x.spv
// Observed: 0.2 s; 5 functions and 726 blocks; the module validates. This shows the cause.
// Why:      for SPIR-V the compiler inlines every call that passes on an `inout` parameter it
//           received itself (doesTypeRequireInline in source/slang/ir-passes/slang-ir-inline.cpp:
//           the argument is not rooted in a local or global variable), `[noinline]` or not. The
//           helpers all pass one `inout State st` along, so the whole call tree becomes one
//           function, and simplifyIR's ReachabilityContext then takes time that grows with about
//           the square of the block count (3,260 blocks 0.5 s; 16,075 blocks 5.1 s; 30,391
//           blocks 19.2 s on the Mac debug build; 0.4, 4.5 and 17.7 s on the Linux release build).
// Mac debug build at 986e2f3d82.
//TEST:COMPARE_COMPUTE(targets=cpu, filecheck-buffer=CHECK):-output-using-type
//TEST:COMPARE_COMPUTE(targets=llvm, filecheck-buffer=CHECK):-output-using-type
//TEST:COMPARE_COMPUTE(targets=vk, filecheck-buffer=CHECK):-output-using-type
//TEST_INPUT:ubuffer(data=[219 3 2 4 3 65 3 0 6 1 2427164921 5 245 2827742332 4 6], stride=4):name=inBuf
RWStructuredBuffer<uint> inBuf;
//TEST_INPUT:ubuffer(data=[0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0], stride=4):out,name=outBuf
RWStructuredBuffer<uint> outBuf;
struct State { uint h; uint o[4]; uint cnt; };
uint mixh(uint h, uint v) { return (h ^ v) * 16777619u; }
[noinline] uint f0(uint x, uint y, inout State st_in)
{
    State st = st_in;
    defer st_in = st;
    uint u0 = x;
    uint u1 = y;
    uint k1 = 0u;
    [loop] for (;;)
    {
        if (k1 >= 3u) break;
        k1++;
        if (((y & 3u) <= u1))
        {
            u0 *= ((43u % (x | 1u)) & (3746132378u * k1));
            st.o[3] += ((k1 + u0) ^ (u1 << (y & 31u)));
        }
        if ((((((u1 | x) & 15u) < 37u) && ((((y << (u0 & 31u)) >= 0u) ? 139u : 57u) >= 86u)) || ((((74u | 8u) & 1u) < 0u) && ((k1 >> (u0 & 31u)) <= 1u))))
        {
            u0 = ((x ^ x) % (5u | 1u));
            if (((2u ^ u1) > 4u))
            {
                continue;
            }
            if (((y & 7u) <= 5u))
            {
                return 0u;
            }
            if ((((x + u1) >= 0u) && ((k1 % (867727165u | 1u)) != 5u)))
            {
                return (y / (47u | 1u));
            }
        }
        else
        {
            u0 ^= st.h;
            u0 ^= st.h;
            if ((!((k1 & u0) == 1u) && !((u1 + k1) > 5u)))
            {
                continue;
            }
            u0 ^= st.h;
        }
        defer st.h = mixh(st.h, y);
    }
    if (((((x / (4u | 1u)) <= u0) ? x : x) > 0u))
    {
        uint w2 = 0u;
        L3: while (w2 > 0u)
        {
            w2--;
            if ((((((((((y ^ 1u) & 3u) <= 6u) ? 255u : 9u) == 4162044038u) ? x : x) & 1u) >= 249u) || (((3u & w2) <= 140u) && (((4u ^ w2) & 1u) <= u1))))
            {
                break;
            }
            if ((w2 > 5u))
            {
                continue;
            }
        }
        if ((((((1u + u1) & 15u) == 7u) || (((u0 - u1) & 7u) < y)) || ((897017961u & 3u) != y)))
        {
            if (((y < 7u) || (((1u >> (4u & 31u)) == u1) || ((y & 15u) >= 2u))))
            {
                return ((234u >> (u0 & 31u)) << ((y | 8u) & 31u));
            }
            if (((((((u1 * x) & 3u) == u0) ? u0 : u1) & 3u) < 0u))
            {
                return ((2u != x) ? (u1 * u1) : 9u);
            }
        }
        for (uint i4 = 0u; i4 < 0u; i4++)
        {
            u1 ^= st.h;
            if (((239u ^ 8u) == 4u))
            {
                return ((((0u % (u1 | 1u)) & 1u) != 6u) ? 7u : (2u ^ 8u));
            }
            u1 = x;
        }
    }
    for (uint i5 = 0u; i5 < (2248780527u & 3u); i5++)
    {
        uint k6 = 0u;
        for (;;)
        {
            if (k6 >= 4u) break;
            k6++;
            if ((((1u ^ u0) > 5u) && (((i5 + i5) > k6) && ((228u + y) <= 3u))))
            {
                continue;
            }
            if ((((3468521638u & 7u) >= 1u) && ((2u < 7u) && (((k6 + k6) & 3u) > 2u))))
            {
                break;
            }
            if ((((((x & u1) & 7u) > u0) || (((72u & 3u) & 1u) != 0u)) && ((k6 & 15u) < 9u)))
            {
                continue;
            }
            if ((((2240129689u | u0) & 3u) < 7u))
            {
                continue;
            }
            if ((x >= 0u))
            {
                break;
            }
        }
        uint d7 = 0u;
        do
        {
            d7++;
            if ((((u1 ^ u1) > 6u) && (i5 >= 6u)))
            {
                return ((((y - i5) > 4u) ? x : 4u) + (x & u0));
            }
            if ((((2u - 9u) & 1u) > d7))
            {
                return ((4u + u0) ^ (i5 ^ i5));
            }
            st.cnt += 1u;
            if ((((i5 / (u0 | 1u)) & 15u) != 5u))
            {
                continue;
            }
        } while (d7 < ((y / (i5 | 1u)) & 3u));
        if ((((((u1 + x) != 4u) ? u0 : 0u) & 1u) <= 3u))
        {
            u1 = (i5 / (u0 | 1u));
            if ((((70u | 7u) & 15u) < 4u))
            {
                return ((i5 + y) + (i5 ^ 3951856147u));
            }
        }
        else
        {
            if (((((((i5 ^ u1) & 1u) < x) ? 151u : 8u) & 1u) != 6u))
            {
                continue;
            }
            st.h = mixh(st.h, ((110u - 1533374276u) >> ((153u * 2933566173u) & 31u)));
            st.cnt += 1u;
        }
    }
    return (((0u + 75u) <= 1u) ? u0 : (x << (254u & 31u)));
}
[noinline] uint f1(uint x, uint y, inout State st_in)
{
    State st = st_in;
    defer st_in = st;
    uint u0 = x;
    uint u1 = y;
    uint t1 = (((7u != x) ? 4143782092u : y) ^ ((((x ^ 2u) & 1u) > 4u) ? y : x));
    if (!(((((y >> (u1 & 31u)) >= y) ? f0(y, t1, st) : f0(t1, u1, st)) & 7u) != 7u))
    {
        if (((f0(196u, x, st) & 7u) <= 2u))
        {
            if (((((((x % (6u | 1u)) & 1u) < 3830300414u) ? f0(u1, u1, st) : f0(x, t1, st)) & 7u) <= 0u))
            {
                return ((4u * y) * (((((204u << (u1 & 31u)) > 3u) ? x : t1) < u1) ? 0u : t1));
            }
            uint t2 = ((u1 ^ 22u) - (t1 - 8u));
            u0 += f0(x, t1, st);
        }
        else
        {
            st.cnt += 1u;
            t1 += ((((2725659393u * t1) & 7u) < 2u) ? f0(5u, 228u, st) : (2u ^ x));
            t1 += (4u ^ ((((((t1 - u1) & 7u) < 6u) ? 2u : t1) >= 2u) ? t1 : u1));
            if (((((((3u + 6u) & 1u) >= 8u) ? f0(x, u1, st) : f0(0u, t1, st)) & 7u) < 1u))
            {
                return y;
            }
            if ((((((u1 >> (u1 & 31u)) == 0u) ? f0(u0, 3586518830u, st) : f0(t1, t1, st)) & 7u) > 5u))
            {
                return ((((99u << (y & 31u)) <= 0u) || (((0u / (1u | 1u)) & 7u) == y)) ? (((u0 ^ u0) > 60u) ? 247u : 5u) : (t1 / (x | 1u)));
            }
        }
        uint t3 = (u0 + (u0 - 1492614598u));
        if (((((((u1 ^ t1) & 15u) < y) ? f0(11u, x, st) : f0(x, y, st)) & 7u) > 5u))
        {
            return t3;
        }
        st.h = mixh(st.h, (((u0 + u0) > t1) ? 5u : ((7u <= 6u) ? t1 : t3)));
        if (((((f0(u0, 1972494165u, st) & 7u) >= 4u) && ((f0(9u, u0, st) & 7u) != 0u)) && (((((y & 3u) <= 3u) ? 5u : 8u) & 7u) == 1u)))
        {
            return ((t1 % (y | 1u)) - (u0 << (u1 & 31u)));
        }
    }
    else
    {
        t1 = f0(3u, y, st);
        for (uint i4 = 0u; i4 < 4u; i4++)
        {
            if ((((822614054u | u1) > x) && ((((((2u ^ u0) & 3u) != 6u) ? f0(u1, 224u, st) : f0(i4, 48u, st)) & 7u) != 1u)))
            {
                continue;
            }
            u0 += (((i4 ^ 8u) != i4) ? f0(i4, i4, st) : f0(i4, x, st));
        }
        if (((x & 7u) >= 4u))
        {
            if (((u0 + x) >= t1))
            {
                return 1u;
            }
            if (!((u0 + y) == y))
            {
                return (u1 * (7u & 8u));
            }
        }
        else
        {
            if ((((8u | u1) & 1u) < 225u))
            {
                return ((((t1 & u1) & 7u) <= 4u) ? u1 : (x & x));
            }
            st.cnt += 1u;
            if ((x < u0))
            {
                return ((t1 / (x | 1u)) | (7u * 7u));
            }
            defer { st.cnt += 1u; st.h = mixh(st.h, (((((999556354u | t1) & 7u) != 1u) && ((40u & 15u) <= 8u)) ? (y * y) : 3u)); }
        }
    }
    uint d5 = 0u;
    L6: do
    {
        d5++;
        st.o[0] += (x - t1);
        u1 += (!(((25u << (y & 31u)) & 15u) >= 3u) ? f0(u0, t1, st) : f0(u0, t1, st));
        if (((((((((9u & u1) & 1u) <= 4u) ? u1 : t1) & 3u) < 3u) && (d5 >= 5u)) || (((f0(u1, 193u, st) & 7u) <= 5u) && ((d5 ^ u0) > 4u))))
        {
            if (((f0(u0, x, st) & 7u) < 6u))
            {
                break;
            }
            if (!(((f0(54u, u0, st) & 7u) == 2u) && ((f0(1u, u1, st) & 7u) == 0u)))
            {
                continue;
            }
            if (((t1 & 15u) >= x))
            {
                continue;
            }
            if ((((9u & 7u) > 0u) && (((3004415684u >> (u1 & 31u)) & 1u) < d5)))
            {
                break;
            }
            if ((((((2077151925u > 0u) ? u1 : u0) & 3u) == u0) && ((((((u0 + 2u) < t1) ? f0(4u, 0u, st) : f0(x, u0, st)) & 7u) == 4u) && (4u <= 0u))))
            {
                break;
            }
        }
        else
        {
            if (((((f0(9u, t1, st) & 7u) < 1u) || (3994970338u > 5u)) && (((((u1 & 15u) > 4u) ? f0(8u, y, st) : f0(y, u0, st)) & 7u) > 3u)))
            {
                continue;
            }
            if (((f0(u0, x, st) & 7u) < 5u))
            {
                continue;
            }
        }
        if ((d5 >= y))
        {
            if (((f0(y, 13u, st) & 7u) != 1u))
            {
                continue;
            }
            if (((((((u1 - d5) & 1u) <= 4u) ? f0(2386448911u, u0, st) : f0(u0, x, st)) & 7u) == 4u))
            {
                break;
            }
            if (((((f0(x, x, st) & 7u) < 4u) || ((y << (5u & 31u)) > 2u)) && (u0 <= 6u)))
            {
                break;
            }
            if ((((f0(248u, t1, st) & 7u) > 1u) && ((((336958840u - t1) & 3u) < 2u) || ((2u ^ 0u) < 198u))))
            {
                break L6;
            }
        }
    } while (d5 < ((9u << (y & 31u)) & 1u));
    u0 += f0(t1, x, st);
    u0 ^= f0(t1, u0, st);
    return (u0 + (0u / (0u | 1u)));
}
[noinline] uint f2(uint x, uint y, inout State st_in)
{
    State st = st_in;
    defer st_in = st;
    uint u0 = x;
    uint u1 = y;
    if (((f0(u1, u0, st) & 7u) < 7u))
    {
        return (((((((8u + u0) & 7u) < 3u) ? x : x) & 3u) == 6u) ? (u1 << (u0 & 31u)) : (((u0 ^ u0) != x) ? 140u : x));
    }
    if (((f0(x, 9u, st) & 7u) >= 0u))
    {
        for (uint i1 = 0u; i1 < 4u; i1++)
        {
            uint t2 = (2u ^ x);
            if ((((((7u * 222u) & 3u) > u1) || (((u1 / (y | 1u)) & 1u) != i1)) && (((i1 ^ y) & 1u) >= 4u)))
            {
                break;
            }
        }
        if (((f0(6u, 1u, st) & 7u) != 3u))
        {
            if (((((x % (u0 | 1u)) <= 0u) && (((57u ^ u1) & 7u) <= u0)) || ((u0 >> (u0 & 31u)) == 168u)))
            {
                return ((u0 % (y | 1u)) ^ (u0 * 4u));
            }
            if (((u1 << (u1 & 31u)) > 4202598666u))
            {
                return ((0u * u1) << ((u1 ^ x) & 31u));
            }
        }
        L4: for (uint i3 = 0u; i3 < 3u; i3++)
        {
            if (((i3 & 15u) <= y))
            {
                break;
            }
            if ((((y - u0) & 3u) >= 7u))
            {
                return 199u;
            }
            if (((((u0 ^ 9u) >= u1) ? 5u : 1u) >= 6u))
            {
                break L4;
            }
            uint t5 = ((3u | u0) + (u1 ^ u1));
        }
        if ((((((9u - y) & 1u) == 7u) || ((f1(5u, 9u, st) & 7u) != 2u)) || !(((u0 ^ 1u) & 1u) > u0)))
        {
            if (((((f0(1u, x, st) & 7u) <= 0u) && (((u0 & u1) & 15u) <= 3u)) || (((7u <= 2u) ? u0 : x) <= u0)))
            {
                return u0;
            }
            if ((u0 < u1))
            {
                return ((2127665710u << (u0 & 31u)) % (x | 1u));
            }
            if ((((f1(x, u1, st) & 7u) == 4u) || (u1 <= 1u)))
            {
                return ((((7u & 1u) <= 12u) ? y : y) / ((1u / (x | 1u)) | 1u));
            }
            if (((u0 ^ 843157836u) < u1))
            {
                return ((y + 192u) >> ((u0 | 8u) & 31u));
            }
        }
        else
        {
            if (!(((1u << (1u & 31u)) & 7u) == 1u))
            {
                return 1264802104u;
            }
            if (((f1(x, 233u, st) & 7u) <= 3u))
            {
                return u1;
            }
            if ((((f1(8u, y, st) & 7u) >= 4u) || (((((y << (688626824u & 31u)) < 7u) ? f0(u1, x, st) : f0(7u, y, st)) & 7u) < 0u)))
            {
                return (7u >> ((7u + 144u) & 31u));
            }
        }
        if ((((f0(2u, 3u, st) & 7u) == 7u) || ((0u / (69u | 1u)) == 0u)))
        {
            if (!(((((x != 6u) ? f1(9u, x, st) : f0(x, u1, st)) & 7u) < 6u) && ((f0(u0, x, st) & 7u) > 6u)))
            {
                return (u0 / (3u | 1u));
            }
            if ((((((x & 7u) == 7u) ? f1(u1, x, st) : f1(y, u1, st)) & 7u) == 6u))
            {
                return ((u1 >> (u0 & 31u)) >> ((((((((((u1 & x) & 15u) != 4u) ? x : y) & 3u) <= 7u) ? 86u : 1177901952u) >= 5u) ? x : x) & 31u));
            }
            u1 ^= (!((u0 + y) > 5u) ? f1(x, 126u, st) : (x | u1));
        }
        else
        {
            if (((f0(y, 2120482255u, st) & 7u) != 2u))
            {
                return 0u;
            }
            u0 ^= f0(151u, y, st);
            if ((((((((u0 & x) > u0) ? u1 : 7u) & 1u) <= 63u) && ((0u % (1386313855u | 1u)) <= 223u)) || ((f0(1u, u1, st) & 7u) == 7u)))
            {
                return ((((6u ^ 6u) > 5u) ? u0 : 21u) + (((y + u0) != 5u) ? u0 : x));
            }
        }
    }
    uint t6 = (y + ((((u1 & x) & 1u) > 3u) ? 7u : u1));
    uint t7 = y;
    return (((x << (3u & 31u)) >= x) ? (y | u1) : (9u + u0));
}
[noinline] void run(uint a0, uint a1, uint a2, uint a3, inout State st_in)
{
    State st = st_in;
    defer st_in = st;
    uint v0 = a0;
    uint v1 = a1;
    uint v2 = a2;
    uint v3 = a3;
    uint arr[4] = { a0, a1, a2, a3 };
    v1 = f1(v3, 100u, st);
    v3 ^= f0(v3, a0, st);
    v3 = ((((3919549886u << (1u & 31u)) > 0u) && ((4u + a0) < arr[(7u) & 3u])) ? f0(v2, 4u, st) : (a1 * v0));
    defer st.h = mixh(st.h, ((410516104u ^ v1) / ((v2 % (arr[(a3) & 3u] | 1u)) | 1u)));
    uint d1 = 0u;
    do
    {
        d1++;
        v3 = (((116u << (a3 & 31u)) != d1) ? f0(v1, a0, st) : f0(v3, 454294033u, st));
        uint w2 = ((v0 + d1) & 1u);
        while (w2 > 0u)
        {
            w2--;
            for (uint i3 = 0u; i3 < ((v1 + 1913339629u) & 7u); i3++)
            {
                for (uint i4 = 0u; i4 < (v1 & 1u); i4++)
                {
                    arr[(v2) & 3u] += ((((4u & 15u) == 4u) && (((w2 & i3) & 3u) >= 3u)) ? (v1 ^ a0) : (9u ^ v0));
                    if ((((v2 & 15u) != 3u) && (0u == 1u)))
                    {
                        return;
                    }
                }
                if (((f2(arr[(9u) & 3u], 9u, st) & 7u) > 5u))
                {
                    uint t5 = ((v2 | a1) << ((arr[(354227253u) & 3u] % (4u | 1u)) & 31u));
                    if (((f1(v2, a0, st) & 7u) >= 6u))
                    {
                        continue;
                    }
                    st.o[3] += ((v3 >> (3u & 31u)) / ((4u << (arr[(v1) & 3u] & 31u)) | 1u));
                    st.o[1] += ((v1 + i3) >> ((4u + v3) & 31u));
                    v1 += (((((44u - 9u) & 7u) >= 6u) ? d1 : v0) ^ 9u);
                }
                if ((((v0 + 8u) < 0u) && !(1445819489u == 6u)))
                {
                    if (((((((4u + a3) & 7u) < 4u) ? f0(173u, v1, st) : f1(a0, 873072804u, st)) & 7u) <= 5u))
                    {
                        continue;
                    }
                    arr[(v1) & 3u] += (((((8u - i3) & 15u) != arr[(a1) & 3u]) && ((8u & 15u) >= 9u)) ? (3u - arr[(a1) & 3u]) : (88u ^ a3));
                }
                else
                {
                    if ((!(52u > w2) || (((197u & 3u) != 2u) || (((a1 + 8u) & 15u) != 7u))))
                    {
                        return;
                    }
                    if (((a0 / (v3 | 1u)) <= arr[(9u) & 3u]))
                    {
                        break;
                    }
                    defer v0 ^= st.h;
                }
            }
            uint w6 = ((a0 << (arr[(a2) & 3u] & 31u)) & 1u);
            L7: [loop] while (w6 > 0u)
            {
                w6--;
                if (((((d1 - arr[(a2) & 3u]) & 7u) != 5u) && (((a3 % (a3 | 1u)) == a1) || (2240363010u != 5u))))
                {
                    st.o[3] += (((((a0 - 4u) & 1u) != v1) ? 175u : 6u) ^ v1);
                    if ((((81u | 8u) & 15u) != 1u))
                    {
                        break;
                    }
                    if ((((v3 ^ a1) & 3u) < 0u))
                    {
                        break;
                    }
                }
                uint t8 = ((w6 + v0) + (arr[(d1) & 3u] ^ w6));
                if (((((arr[(v3) & 3u] - w6) & 3u) != v0) || (((((a3 & 1u) == w6) ? a2 : v3) & 1u) >= 2u)))
                {
                    return;
                }
                if (!(((a2 + a1) != v0) || ((a0 >> (v1 & 31u)) <= 2u)))
                {
                    break L7;
                }
            }
            uint d9 = 0u;
            L10: do
            {
                d9++;
                v1 ^= f1(v2, 1451544638u, st);
                if ((((((8u & 15u) > v3) ? f0(a0, v0, st) : f1(2044616690u, a2, st)) & 7u) != 7u))
                {
                    st.h = mixh(st.h, (v3 >> ((7u + d9) & 31u)));
                    if ((((((3u * 0u) & 7u) >= 5u) || ((v2 & 7u) != 0u)) || ((((((4u - d1) != a2) ? f2(a1, d1, st) : f2(d1, w2, st)) & 7u) < 3u) || ((v3 & 1u) != 3u))))
                    {
                        break;
                    }
                }
                if (((f2(v0, a2, st) & 7u) != 0u))
                {
                    if ((!((f1(v3, a2, st) & 7u) < 4u) || (((((d1 % (a1 | 1u)) >= 1u) ? f1(a0, v3, st) : f0(9u, v2, st)) & 7u) != 2u)))
                    {
                        break;
                    }
                    if ((((arr[(w2) & 3u] | a0) & 15u) > 1u))
                    {
                        break L10;
                    }
                    if (!((((((5u - v2) & 1u) >= 5u) ? f0(128u, 6u, st) : f1(d1, v2, st)) & 7u) < 4u))
                    {
                        continue;
                    }
                    uint t11 = ((v2 - 2740811364u) % ((v2 | d9) | 1u));
                }
                uint k12 = 0u;
                L13: for (;;)
                {
                    if (k12 >= 4u) break;
                    k12++;
                    v1 = (68u ^ a2);
                    st.o[0] += (a0 | (4u ^ 5u));
                    if (!((arr[(v2) & 3u] << (w2 & 31u)) == 0u))
                    {
                        continue;
                    }
                    uint t14 = (1u % ((v3 & arr[(arr[(w2) & 3u]) & 3u]) | 1u));
                    if (((v1 & 3u) == a2))
                    {
                        continue;
                    }
                }
            } while (d9 < ((((141u & 7u) <= 6u) ? a0 : w2) & 7u));
        }
    } while (d1 < 4u);
    st.o[3] += ((a0 << (a2 & 31u)) + (9u ^ 3413286993u));
    L16: for (uint i15 = 0u; i15 < (a3 & 1u); i15++)
    {
        if (((f0(2039891212u, a0, st) & 7u) != 4u))
        {
            break;
        }
        if (((((arr[(v0) & 3u] & a2) <= a1) && ((f0(v1, v0, st) & 7u) != 7u)) || ((((v1 * arr[(a2) & 3u]) & 3u) == 3491117660u) && ((((((arr[(v2) & 3u] ^ v3) & 15u) > 2u) ? v0 : arr[(v2) & 3u]) & 1u) > 3u))))
        {
            uint w17 = ((a0 % (arr[(85u) & 3u] | 1u)) & 1u);
            while (w17 > 0u)
            {
                w17--;
                uint t18 = (!((3734919602u & 1u) < a0) ? ((((v1 / (i15 | 1u)) & 1u) > arr[(a1) & 3u]) ? a2 : arr[(i15) & 3u]) : (v3 >> (a2 & 31u)));
                v0 ^= st.h;
                if ((a2 < 7u))
                {
                    if (((((f2(a1, a0, st) & 7u) <= 1u) && ((v1 / (i15 | 1u)) <= a1)) || (((v1 & 1u) < 3u) && ((8u & 15u) > 6u))))
                    {
                        continue;
                    }
                    v0 = f1(a1, v1, st);
                    uint t19 = ((a3 | 219u) + v3);
                    if ((!((f1(i15, t18, st) & 7u) != 3u) || (((f0(4u, a2, st) & 7u) < 2u) || ((arr[(a0) & 3u] << (a1 & 31u)) > 5u))))
                    {
                        return;
                    }
                    if ((1301935337u <= 7u))
                    {
                        break;
                    }
                }
                uint w20 = 0u;
                while (w20 > 0u)
                {
                    w20--;
                    if ((((((((arr[(t18) & 3u] << (i15 & 31u)) & 15u) >= 1u) ? f0(a2, t18, st) : f2(2u, 145u, st)) & 7u) > 4u) && !((1927439246u - i15) <= w17)))
                    {
                        return;
                    }
                    if (((v2 & 1u) != arr[(arr[(232u) & 3u]) & 3u]))
                    {
                        return;
                    }
                    if ((0u <= 6u))
                    {
                        break;
                    }
                }
            }
            uint w21 = 4u;
            [MaxIters(8)] while (w21 > 0u)
            {
                w21--;
                arr[(w21) & 3u] += ((a1 / (v1 | 1u)) << ((v3 / (187u | 1u)) & 31u));
                uint w22 = ((73u & arr[(v0) & 3u]) & 7u);
                while (w22 > 0u)
                {
                    w22--;
                    if (((v1 * v3) < a0))
                    {
                        break;
                    }
                    if ((((2u | 3u) & 3u) >= i15))
                    {
                        continue;
                    }
                    if (((a2 >> (7u & 31u)) >= w21))
                    {
                        return;
                    }
                    if ((((i15 & 15u) == 3u) || ((f2(a1, a3, st) & 7u) != 2u)))
                    {
                        break;
                    }
                    if ((((v1 * a0) & 15u) >= 7u))
                    {
                        break;
                    }
                }
                st.h = mixh(st.h, ((v1 / (a2 | 1u)) % ((v2 - a2) | 1u)));
                for (uint i23 = 0u; i23 < ((((8u - w21) < 4u) ? v1 : arr[(v1) & 3u]) & 3u); i23++)
                {
                    if ((((i15 & arr[(v2) & 3u]) & 15u) == 3u))
                    {
                        break;
                    }
                    if (((((f2(v3, arr[(4u) & 3u], st) & 7u) > 2u) || ((((((117u + 2u) & 7u) >= 6u) ? f1(3035420887u, a2, st) : f2(7u, 4u, st)) & 7u) < 0u)) || ((((arr[(a2) & 3u] ^ 3u) & 7u) <= 2u) && ((f0(9u, arr[(v0) & 3u], st) & 7u) != 7u))))
                    {
                        break;
                    }
                }
                for (uint i24 = 0u; i24 < 3u; i24++)
                {
                    v1 ^= f0(3u, 168u, st);
                    v2 ^= f0(i24, a0, st);
                    st.o[3] += ((v3 ^ 2788416760u) >> (a1 & 31u));
                }
            }
            v2 ^= f0(arr[(a2) & 3u], a2, st);
            uint k25 = 0u;
            for (;;)
            {
                if (k25 >= (arr[(138u) & 3u] & 3u)) break;
                k25++;
                v3 += ((((((a0 ^ a1) == 3u) ? arr[(1u) & 3u] : arr[(v2) & 3u]) & 1u) < 7u) ? f2(a3, v0, st) : f2(83u, a0, st));
                uint t26 = (((((v1 / (k25 | 1u)) & 1u) >= 4u) && ((5u % (a0 | 1u)) < 5u)) ? (a1 & arr[(arr[(arr[(a1) & 3u]) & 3u]) & 3u]) : (v3 << (a1 & 31u)));
            }
        }
        if ((((v2 & 7u) < a3) && (((((a0 * v2) & 1u) < arr[(3848282041u) & 3u]) ? a3 : a3) > 7u)))
        {
            break L16;
        }
    }
    v1 ^= f0(v1, 48u, st);
}
void doOne(uint a0, uint a1, uint a2, uint a3, out uint res[7])
{
    State st; st.h = 2166136261u; st.cnt = 0u;
    st.o[0] = 0u; st.o[1] = 0u; st.o[2] = 0u; st.o[3] = 0u;
    run(a0, a1, a2, a3, st);
    res[0] = st.h; res[1] = st.o[0]; res[2] = st.o[1]; res[3] = st.o[2]; res[4] = st.o[3];
    res[5] = st.cnt; res[6] = 0u;
}

[numthreads(1,1,1)]
void computeMain()
{
    uint res[7];
    for (uint t = 0u; t < 4u; t++)
    {
        doOne(inBuf[t * 4u], inBuf[t * 4u + 1u], inBuf[t * 4u + 2u], inBuf[t * 4u + 3u], res);
        for (uint j = 0u; j < 7u; j++) outBuf[t * 7u + j] = res[j];
    }
}
// CHECK: type: uint32_t
// CHECK-NEXT: {{^}}4034807352{{$}}
// CHECK-NEXT: {{^}}0{{$}}
// CHECK-NEXT: {{^}}0{{$}}
// CHECK-NEXT: {{^}}0{{$}}
// CHECK-NEXT: {{^}}1038296121{{$}}
// CHECK-NEXT: {{^}}30{{$}}
// CHECK-NEXT: {{^}}0{{$}}
// CHECK-NEXT: {{^}}2903729547{{$}}
// CHECK-NEXT: {{^}}0{{$}}
// CHECK-NEXT: {{^}}0{{$}}
// CHECK-NEXT: {{^}}0{{$}}
// CHECK-NEXT: {{^}}2783129033{{$}}
// CHECK-NEXT: {{^}}19{{$}}
// CHECK-NEXT: {{^}}0{{$}}
// CHECK-NEXT: {{^}}3507723831{{$}}
// CHECK-NEXT: {{^}}0{{$}}
// CHECK-NEXT: {{^}}0{{$}}
// CHECK-NEXT: {{^}}0{{$}}
// CHECK-NEXT: {{^}}2783127355{{$}}
// CHECK-NEXT: {{^}}16{{$}}
// CHECK-NEXT: {{^}}0{{$}}
// CHECK-NEXT: {{^}}1458574307{{$}}
// CHECK-NEXT: {{^}}0{{$}}
// CHECK-NEXT: {{^}}0{{$}}
// CHECK-NEXT: {{^}}0{{$}}
// CHECK-NEXT: {{^}}4186121298{{$}}
// CHECK-NEXT: {{^}}22{{$}}
// CHECK-NEXT: {{^}}0{{$}}
