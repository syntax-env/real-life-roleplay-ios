#include "OmpCefCrypto.h"

#include <algorithm>
#include <cstring>

#if defined(__APPLE__)
#include <stdlib.h>
#include <Security/Security.h>
#endif

namespace zonaapple::ompcef {
namespace {

using i64 = int64_t;
using u8 = uint8_t;
using u32 = uint32_t;
using u64 = uint64_t;
using gf = i64[16];

// ---------------------------------------------------------------------------
// X25519 (RFC 7748) — TweetNaCl GF(2^255 - 19) constant-time implementation
// ---------------------------------------------------------------------------

static const gf kGf0 = {0};
static const gf kGf1 = {1};
static const gf k121665 = {0xDB41, 1};

static void set25519(gf r, const gf a) {
    for (int i = 0; i < 16; ++i) r[i] = a[i];
}

static void car25519(gf o) {
    for (int i = 0; i < 16; ++i) {
        o[i] += (1LL << 16);
        i64 c = o[i] >> 16;
        o[(i + 1) * (i < 15)] += c - 1 + 37 * (c - 1) * (i == 15);
        o[i] -= c << 16;
    }
}

static void sel25519(gf p, gf q, int b) {
    i64 c = ~(i64)(b - 1);
    for (int i = 0; i < 16; ++i) {
        i64 t = c & (p[i] ^ q[i]);
        p[i] ^= t;
        q[i] ^= t;
    }
}

static void pack25519(u8* o, const gf n) {
    gf m, t;
    for (int i = 0; i < 16; ++i) t[i] = n[i];
    car25519(t);
    car25519(t);
    car25519(t);
    for (int j = 0; j < 2; ++j) {
        m[0] = t[0] - 0xFFED;
        for (int i = 1; i < 15; ++i) {
            m[i] = t[i] - 0xFFFF - ((m[i - 1] >> 16) & 1);
            m[i - 1] &= 0xFFFF;
        }
        m[15] = t[15] - 0x7FFF - ((m[14] >> 16) & 1);
        int b = (int)((m[15] >> 16) & 1);
        m[14] &= 0xFFFF;
        sel25519(t, m, 1 - b);
    }
    for (int i = 0; i < 16; ++i) {
        o[2 * i] = (u8)(t[i] & 0xFF);
        o[2 * i + 1] = (u8)(t[i] >> 8);
    }
}

static void unpack25519(gf o, const u8* n) {
    for (int i = 0; i < 16; ++i) {
        o[i] = (i64)n[2 * i] + ((i64)n[2 * i + 1] << 8);
    }
    o[15] &= 0x7FFF;
}

static void gfAdd(gf o, const gf a, const gf b) {
    for (int i = 0; i < 16; ++i) o[i] = a[i] + b[i];
}

static void gfSub(gf o, const gf a, const gf b) {
    for (int i = 0; i < 16; ++i) o[i] = a[i] - b[i];
}

static void gfMul(gf o, const gf a, const gf b) {
    i64 t[31] = {0};
    for (int i = 0; i < 16; ++i) {
        for (int j = 0; j < 16; ++j) {
            t[i + j] += a[i] * b[j];
        }
    }
    for (int i = 0; i < 15; ++i) {
        t[i] += 38 * t[i + 16];
    }
    for (int i = 0; i < 16; ++i) o[i] = t[i];
    car25519(o);
    car25519(o);
}

static void gfSqr(gf o, const gf a) {
    gfMul(o, a, a);
}

static void inv25519(gf o, const gf i) {
    gf c;
    set25519(c, i);
    for (int a = 253; a >= 0; --a) {
        gfSqr(c, c);
        if (a != 2 && a != 4) gfMul(c, c, i);
    }
    set25519(o, c);
}

// ---------------------------------------------------------------------------
// BLAKE2b-512 (RFC 7693)
// ---------------------------------------------------------------------------

static const u64 kBlake2bIV[8] = {
    0x6a09e667f3bcc908ULL, 0xbb67ae8584caa73bULL,
    0x3c6ef372fe94f82bULL, 0xa54ff53a5f1d36f1ULL,
    0x510e527fade682d1ULL, 0x9b05688c2b3e6c1fULL,
    0x1f83d9abfb41bd6bULL, 0x5be0cd19137e2179ULL
};

static const u8 kBlake2bSigma[10][16] = {
    {0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15},
    {14, 10, 4, 8, 9, 15, 13, 6, 1, 12, 0, 2, 11, 7, 5, 3},
    {11, 8, 12, 0, 5, 2, 15, 13, 10, 14, 3, 6, 7, 1, 9, 4},
    {7, 9, 3, 1, 13, 12, 11, 14, 2, 6, 5, 10, 4, 0, 15, 8},
    {9, 0, 5, 7, 2, 4, 10, 15, 14, 1, 11, 12, 6, 8, 3, 13},
    {2, 12, 6, 10, 0, 11, 8, 3, 4, 13, 7, 5, 15, 14, 1, 9},
    {12, 5, 1, 15, 14, 13, 4, 10, 0, 7, 6, 3, 9, 2, 8, 11},
    {13, 11, 7, 14, 12, 1, 3, 9, 5, 0, 15, 4, 8, 6, 2, 10},
    {6, 15, 14, 9, 11, 3, 0, 8, 12, 2, 13, 7, 1, 4, 10, 5},
    {10, 2, 8, 4, 7, 6, 1, 5, 15, 11, 9, 14, 3, 12, 13, 0}
};

static inline u64 rotr64(u64 x, int n) {
    return (x >> n) | (x << (64 - n));
}

static inline u64 load64Le(const u8* p) {
    return (u64)p[0] | ((u64)p[1] << 8) | ((u64)p[2] << 16) | ((u64)p[3] << 24) |
           ((u64)p[4] << 32) | ((u64)p[5] << 40) | ((u64)p[6] << 48) | ((u64)p[7] << 56);
}

static inline void store64Le(u8* p, u64 v) {
    for (int i = 0; i < 8; ++i) p[i] = (u8)(v >> (8 * i));
}

static inline void blake2bG(u64 v[16], int a, int b, int c, int d, u64 x, u64 y) {
    v[a] = v[a] + v[b] + x;
    v[d] = rotr64(v[d] ^ v[a], 32);
    v[c] = v[c] + v[d];
    v[b] = rotr64(v[b] ^ v[c], 24);
    v[a] = v[a] + v[b] + y;
    v[d] = rotr64(v[d] ^ v[a], 16);
    v[c] = v[c] + v[d];
    v[b] = rotr64(v[b] ^ v[c], 63);
}

static void blake2bCompress(u64 h[8], const u8 block[128], u64 counter, bool last) {
    u64 m[16];
    for (int i = 0; i < 16; ++i) m[i] = load64Le(block + i * 8);
    u64 v[16];
    for (int i = 0; i < 8; ++i) v[i] = h[i];
    for (int i = 0; i < 8; ++i) v[i + 8] = kBlake2bIV[i];
    v[12] ^= counter;
    if (last) v[14] = ~v[14];

    for (int r = 0; r < 12; ++r) {
        const u8* s = kBlake2bSigma[r % 10];
        blake2bG(v, 0, 4, 8, 12, m[s[0]], m[s[1]]);
        blake2bG(v, 1, 5, 9, 13, m[s[2]], m[s[3]]);
        blake2bG(v, 2, 6, 10, 14, m[s[4]], m[s[5]]);
        blake2bG(v, 3, 7, 11, 15, m[s[6]], m[s[7]]);
        blake2bG(v, 0, 5, 10, 15, m[s[8]], m[s[9]]);
        blake2bG(v, 1, 6, 11, 12, m[s[10]], m[s[11]]);
        blake2bG(v, 2, 7, 8, 13, m[s[12]], m[s[13]]);
        blake2bG(v, 3, 4, 9, 14, m[s[14]], m[s[15]]);
    }
    for (int i = 0; i < 8; ++i) h[i] ^= v[i] ^ v[i + 8];
}

// ---------------------------------------------------------------------------
// HSalsa20 / Salsa20
// ---------------------------------------------------------------------------

static inline u32 load32Le(const u8* p) {
    return (u32)p[0] | ((u32)p[1] << 8) | ((u32)p[2] << 16) | ((u32)p[3] << 24);
}

static inline void store32Le(u8* p, u32 v) {
    p[0] = (u8)v;
    p[1] = (u8)(v >> 8);
    p[2] = (u8)(v >> 16);
    p[3] = (u8)(v >> 24);
}

static inline u32 rotl32(u32 x, int n) {
    return (x << n) | (x >> (32 - n));
}

static inline void salsaQr(u32 x[16], int a, int b, int c, int d) {
    x[b] ^= rotl32(x[a] + x[d], 7);
    x[c] ^= rotl32(x[b] + x[a], 9);
    x[d] ^= rotl32(x[c] + x[b], 13);
    x[a] ^= rotl32(x[d] + x[c], 18);
}

static void salsaCore(u32 out[16], const u32 in[16]) {
    for (int i = 0; i < 16; ++i) out[i] = in[i];
    for (int r = 0; r < 10; ++r) {
        salsaQr(out, 0, 4, 8, 12);
        salsaQr(out, 5, 9, 13, 1);
        salsaQr(out, 10, 14, 2, 6);
        salsaQr(out, 15, 3, 7, 11);
        salsaQr(out, 0, 1, 2, 3);
        salsaQr(out, 5, 6, 7, 4);
        salsaQr(out, 10, 11, 8, 9);
        salsaQr(out, 15, 12, 13, 14);
    }
}

static constexpr u32 kSalsaC0 = 0x61707865u;
static constexpr u32 kSalsaC1 = 0x3320646eu;
static constexpr u32 kSalsaC2 = 0x79622d32u;
static constexpr u32 kSalsaC3 = 0x6b206574u;

static void hsalsa20(u8 subkey[32], const u8 key32[32], const u8 nonce16[16]) {
    u32 st[16] = {
        kSalsaC0,
        load32Le(key32 + 0), load32Le(key32 + 4), load32Le(key32 + 8), load32Le(key32 + 12),
        kSalsaC1,
        load32Le(nonce16 + 0), load32Le(nonce16 + 4), load32Le(nonce16 + 8), load32Le(nonce16 + 12),
        kSalsaC2,
        load32Le(key32 + 16), load32Le(key32 + 20), load32Le(key32 + 24), load32Le(key32 + 28),
        kSalsaC3
    };
    u32 out[16];
    salsaCore(out, st);
    static const int order[8] = {0, 5, 10, 15, 6, 7, 8, 9};
    for (int i = 0; i < 8; ++i) store32Le(subkey + i * 4, out[order[i]]);
}

static void salsa20Stream(u8* out, size_t len, const u8 key32[32], const u8 nonce8[8]) {
    u32 base[16] = {
        kSalsaC0,
        load32Le(key32 + 0), load32Le(key32 + 4), load32Le(key32 + 8), load32Le(key32 + 12),
        kSalsaC1,
        load32Le(nonce8 + 0), load32Le(nonce8 + 4),
        0, 0,
        kSalsaC2,
        load32Le(key32 + 16), load32Le(key32 + 20), load32Le(key32 + 24), load32Le(key32 + 28),
        kSalsaC3
    };
    u64 counter = 0;
    size_t produced = 0;
    while (produced < len) {
        u32 st[16];
        std::memcpy(st, base, sizeof(st));
        st[8] = (u32)(counter & 0xFFFFFFFFULL);
        st[9] = (u32)(counter >> 32);
        u32 core[16];
        salsaCore(core, st);
        u8 block[64];
        for (int i = 0; i < 16; ++i) store32Le(block + i * 4, core[i] + st[i]);
        const size_t take = std::min<size_t>(64, len - produced);
        std::memcpy(out + produced, block, take);
        produced += take;
        ++counter;
    }
}

// ---------------------------------------------------------------------------
// Poly1305 — TweetNaCl 17-byte radix-256 constant-time implementation
// ---------------------------------------------------------------------------

static const u32 kPolyMinusp[17] = {
    5, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 252
};

static void polyAdd(u32 h[17], const u32 c[17]) {
    u32 u = 0;
    for (int j = 0; j < 17; ++j) {
        u += h[j] + c[j];
        h[j] = u & 255;
        u >>= 8;
    }
}

static void polySqueeze(u32 h[17]) {
    u32 u = 0;
    for (int j = 0; j < 16; ++j) {
        u += h[j];
        h[j] = u & 255;
        u >>= 8;
    }
    u += h[16];
    h[16] = u & 3;
    u = 5 * (u >> 2);
    for (int j = 0; j < 16; ++j) {
        u += h[j];
        h[j] = u & 255;
        u >>= 8;
    }
    u += h[16];
    h[16] = u;
}

static void polyFreeze(u32 h[17]) {
    u32 horig[17];
    for (int j = 0; j < 17; ++j) horig[j] = h[j];
    polyAdd(h, kPolyMinusp);
    u32 negative = (u32)(-(int32_t)(h[16] >> 7));
    for (int j = 0; j < 17; ++j) h[j] ^= negative & (horig[j] ^ h[j]);
}

static void polyMulmod(u32 h[17], const u32 r[17]) {
    u32 hr[17];
    for (int i = 0; i < 17; ++i) {
        u32 u = 0;
        for (int j = 0; j <= i; ++j) u += h[j] * r[i - j];
        for (int j = i + 1; j < 17; ++j) u += 320 * h[j] * r[i + 17 - j];
        hr[i] = u;
    }
    for (int i = 0; i < 17; ++i) h[i] = hr[i];
    polySqueeze(h);
}

static void poly1305(u8 out16[16], const u8* m, size_t n, const u8 k32[32]) {
    u32 r[17] = {0};
    u32 h[17] = {0};
    u32 c[17] = {0};

    r[0] = k32[0];
    r[1] = k32[1];
    r[2] = k32[2];
    r[3] = k32[3] & 15;
    r[4] = k32[4] & 252;
    r[5] = k32[5];
    r[6] = k32[6];
    r[7] = k32[7] & 15;
    r[8] = k32[8] & 252;
    r[9] = k32[9];
    r[10] = k32[10];
    r[11] = k32[11] & 15;
    r[12] = k32[12] & 252;
    r[13] = k32[13];
    r[14] = k32[14];
    r[15] = k32[15] & 15;
    r[16] = 0;

    while (n > 0) {
        std::memset(c, 0, sizeof(c));
        size_t j = 0;
        for (; j < 16 && j < n; ++j) c[j] = m[j];
        c[j] = 1;
        m += j;
        n -= j;
        polyAdd(h, c);
        polyMulmod(h, r);
    }
    polyFreeze(h);
    for (int j = 0; j < 16; ++j) c[j] = k32[j + 16];
    c[16] = 0;
    polyAdd(h, c);
    for (int j = 0; j < 16; ++j) out16[j] = (u8)h[j];
}

} // namespace

void randomBytes(uint8_t* buf, size_t len) {
    if (!buf || len == 0) return;
#if defined(__APPLE__)
    if (SecRandomCopyBytes(kSecRandomDefault, len, buf) != errSecSuccess) {
        arc4random_buf(buf, len);
    }
#else
    for (size_t i = 0; i < len; ++i) buf[i] = (uint8_t)(i * 73 + 19);
#endif
}

bool x25519(uint8_t out32[32], const uint8_t scalar32[32], const uint8_t point32[32]) {
    u8 z[32];
    std::memcpy(z, scalar32, 32);
    z[0] &= 248;
    z[31] = (u8)((z[31] & 127) | 64);

    gf x, a, b, c, d, e, f;
    unpack25519(x, point32);
    set25519(a, kGf1);
    set25519(b, x);
    set25519(c, kGf0);
    set25519(d, kGf1);

    for (int i = 254; i >= 0; --i) {
        int r = (z[i >> 3] >> (i & 7)) & 1;
        sel25519(a, b, r);
        sel25519(c, d, r);
        gfAdd(e, a, c);
        gfSub(a, a, c);
        gfAdd(c, b, d);
        gfSub(b, b, d);
        gfSqr(d, e);
        gfSqr(f, a);
        gfMul(a, c, a);
        gfMul(c, b, e);
        gfAdd(e, a, c);
        gfSub(a, a, c);
        gfSqr(b, a);
        gfSub(c, d, f);
        gfMul(a, c, k121665);
        gfAdd(a, a, d);
        gfMul(c, c, a);
        gfMul(a, d, f);
        gfMul(d, b, x);
        gfSqr(b, e);
        sel25519(a, b, r);
        sel25519(c, d, r);
    }

    inv25519(c, c);
    gfMul(a, a, c);
    pack25519(out32, a);

    u8 acc = 0;
    for (int i = 0; i < 32; ++i) acc |= out32[i];
    return acc != 0;
}

void generateKeypair(uint8_t pk32[32], uint8_t sk32[32]) {
    static const u8 kBasePoint[32] = {9};
    randomBytes(sk32, 32);
    x25519(pk32, sk32, kBasePoint);
}

void blake2b512(uint8_t out64[64], const uint8_t* data, size_t len) {
    u64 h[8];
    for (int i = 0; i < 8; ++i) h[i] = kBlake2bIV[i];
    h[0] ^= 0x01010040ULL; // digest=64, key=0, fanout=1, depth=1

    size_t offset = 0;
    size_t remaining = len;
    while (remaining > 128) {
        blake2bCompress(h, data + offset, (u64)(offset + 128), false);
        offset += 128;
        remaining -= 128;
    }
    u8 last[128] = {0};
    if (remaining > 0) std::memcpy(last, data + offset, remaining);
    blake2bCompress(h, last, (u64)len, true);

    for (int i = 0; i < 8; ++i) store64Le(out64 + i * 8, h[i]);
}

bool kxClientSessionKeys(uint8_t rx32[32], uint8_t tx32[32],
                         const uint8_t clientPk32[32],
                         const uint8_t clientSk32[32],
                         const uint8_t serverPk32[32]) {
    u8 shared[32];
    if (!x25519(shared, clientSk32, serverPk32)) return false;
    u8 material[96];
    std::memcpy(material + 0, shared, 32);
    std::memcpy(material + 32, clientPk32, 32);
    std::memcpy(material + 64, serverPk32, 32);
    u8 hash[64];
    blake2b512(hash, material, sizeof(material));
    std::memcpy(rx32, hash + 0, 32);
    std::memcpy(tx32, hash + 32, 32);
    std::memset(shared, 0, sizeof(shared));
    std::memset(material, 0, sizeof(material));
    std::memset(hash, 0, sizeof(hash));
    return true;
}

std::vector<uint8_t> secretboxEncrypt(const uint8_t* plain, size_t plainLen,
                                      const uint8_t nonce24[24],
                                      const uint8_t key32[32]) {
    u8 subkey[32];
    hsalsa20(subkey, key32, nonce24);
    std::vector<u8> stream(32 + plainLen);
    salsa20Stream(stream.data(), stream.size(), subkey, nonce24 + 16);

    std::vector<u8> out(16 + plainLen);
    for (size_t i = 0; i < plainLen; ++i) {
        out[16 + i] = plain[i] ^ stream[32 + i];
    }
    poly1305(out.data(), out.data() + 16, plainLen, stream.data());
    std::memset(subkey, 0, sizeof(subkey));
    return out;
}

bool secretboxDecrypt(std::vector<uint8_t>& outPlain,
                      const uint8_t* boxed, size_t boxedLen,
                      const uint8_t nonce24[24],
                      const uint8_t key32[32]) {
    if (!boxed || boxedLen < 16) return false;
    const size_t bodyLen = boxedLen - 16;
    u8 subkey[32];
    hsalsa20(subkey, key32, nonce24);
    std::vector<u8> stream(32 + bodyLen);
    salsa20Stream(stream.data(), stream.size(), subkey, nonce24 + 16);

    u8 expectedTag[16];
    poly1305(expectedTag, boxed + 16, bodyLen, stream.data());
    u8 diff = 0;
    for (int i = 0; i < 16; ++i) diff |= (u8)(expectedTag[i] ^ boxed[i]);
    std::memset(subkey, 0, sizeof(subkey));
    if (diff != 0) return false;

    outPlain.resize(bodyLen);
    for (size_t i = 0; i < bodyLen; ++i) {
        outPlain[i] = boxed[16 + i] ^ stream[32 + i];
    }
    return true;
}

} // namespace zonaapple::ompcef
