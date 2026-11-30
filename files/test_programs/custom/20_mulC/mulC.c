// MULS from C (week 9): gcc -Os compiles each multiply here into MULS
// (the .imem's disassembly shows them). The inputs are volatile, so gcc
// can't work any result out at compile time.
//
// Each check sets one bit of the result word at 0x20000000 if it passes:
//   bit 0: an FNV-1a hash of a 13-byte string (h ^= byte; h *= 16777619)
//   bit 1: a degree-4 polynomial by Horner's rule (p = p * x + c), every
//          product overflowing 32 bits
//   bit 2: factorials with wraparound: 13! and 20!, mod 2^32
//   bit 3: a 3x3 signed matrix multiply, with negative entries, -2^31 and
//          sums that overflow
// So when it halts, the word is 0x0000000f. Each value is also stored, from
// 0x20000200 (FNV, polynomial, 13!, 20!, then the matrix by rows), so a
// failing run shows which one is wrong; .results.dmem checks those too.
// The expected values come from Python, not from any core.

#include <stdint.h>

#define RESULT (*(volatile uint32_t *)0x20000000)
#define VALUES ((volatile uint32_t *)0x20000200)

static volatile uint8_t text[13] = {'M', 'U', 'L', 'S', ',', ' ', 'f', 'r', 'o', 'm', ' ', 'C', '!'};
static volatile uint32_t coef[5] = {0x9E3779B9, 0x7F4A7C15, 0x85EBCA6B, 0xC2B2AE35, 0x27D4EB2F};
static volatile uint32_t x_in = 0x165667B1;
static volatile uint32_t n_in[2] = {13, 20};
static volatile int32_t a_in[9] = {3, -7, 0x12345, 0x7fffffff, -1, 2, 0x10000, 5, (int32_t)0x80000000};
static volatile int32_t b_in[9] = {-2, 0x10001, 9, 4, -0x7fffffff, 0x8000, 0x10000, -3, 1};

__attribute__((noinline)) static uint32_t fnv1a(void)
{
    uint32_t h = 2166136261u;
    for (int i = 0; i < 13; i++) {
        h ^= text[i];
        h *= 16777619u;
    }
    return h;
}

__attribute__((noinline)) static uint32_t horner(uint32_t x)
{
    uint32_t p = 0;
    for (int i = 0; i < 5; i++) {
        p = p * x + coef[i];
    }
    return p;
}

__attribute__((noinline)) static uint32_t factorial(uint32_t n)
{
    uint32_t f = 1;
    for (uint32_t i = 2; i <= n; i++) {
        f *= i;
    }
    return f;
}

__attribute__((noinline)) static void matmul(int32_t c[9])
{
    for (int i = 0; i < 3; i++) {
        for (int j = 0; j < 3; j++) {
            uint32_t s = 0;     // unsigned: the sums wrap, as they're meant to
            for (int k = 0; k < 3; k++) {
                s += (uint32_t)a_in[3 * i + k] * (uint32_t)b_in[3 * k + j];
            }
            c[3 * i + j] = (int32_t)s;
        }
    }
}

int main(void)
{
    static const uint32_t want_c[9] = {
        0x2344ffde, 0x7fff962d, 0xfffda360, 0x0001fffe, 0xfffefff8,
        0x7fff7ff9, 0xfffe0014, 0x00010005, 0x800b8000,
    };
    uint32_t result = 0;

    uint32_t h = fnv1a();
    VALUES[0] = h;
    if (h == 0x5cb85ede) result |= 1;

    uint32_t p = horner(x_in);
    VALUES[1] = p;
    if (p == 0x16e34b3d) result |= 2;

    uint32_t f13 = factorial(n_in[0]);
    uint32_t f20 = factorial(n_in[1]);
    VALUES[2] = f13;
    VALUES[3] = f20;
    if (f13 == 0x7328cc00 && f20 == 0x82b40000) result |= 4;

    int32_t c[9];
    matmul(c);
    int ok = 1;
    for (int i = 0; i < 9; i++) {
        VALUES[4 + i] = (uint32_t)c[i];
        if ((uint32_t)c[i] != want_c[i]) ok = 0;
    }
    if (ok) result |= 8;

    RESULT = result;
    return 0;
}
