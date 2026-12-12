#pragma once
#include <stdbool.h>
#include <stdint.h>
#include <string.h>
#if defined(__SSE2__)
#include <emmintrin.h>
#endif

typedef struct {
    const uint8_t *parameters[2];  // SPS, PPS (borrowed from input)
    size_t parameterLengths[2];
    size_t bytesWritten;
} ParsedFrame;

// Find the first 00 00 00 01 at or after pos. Overlap by three so a
// delimiter crossing a boundary is tested on the next iteration.
static inline size_t nextStart(const uint8_t *src, size_t length, size_t pos) {
#if defined(__SSE2__)
    while (length - pos >= 16) {
        const uint8_t *p = src + pos;
        __m128i chunk = _mm_loadu_si128((const __m128i *)p);
        if (length - pos >= 64) {
            // Three zero bytes always include one aligned zero pair.
            // Fold four vectors via byte-wise minima to skip 61 starts
            // at once. Any possible match gets the exact check below.
            __m128i ab = _mm_min_epu8(chunk, _mm_loadu_si128((const __m128i *)(p + 16)));
            __m128i cd = _mm_min_epu8(_mm_loadu_si128((const __m128i *)(p + 32)),
                                     _mm_loadu_si128((const __m128i *)(p + 48)));
            __m128i pairs = _mm_cmpeq_epi16(_mm_min_epu8(ab, cd), _mm_setzero_si128());
            if (!_mm_movemask_epi8(pairs)) {
                pos += 61;
                continue;
            }
        }
        unsigned zeros = (unsigned)_mm_movemask_epi8(_mm_cmpeq_epi8(chunk, _mm_setzero_si128()));
        unsigned ones = (unsigned)_mm_movemask_epi8(_mm_cmpeq_epi8(chunk, _mm_set1_epi8(1)));
        unsigned starts = zeros & (zeros >> 1) & (zeros >> 2) & (ones >> 3);
        if (starts) return pos + (unsigned)__builtin_ctz(starts);
        pos += 13;
    }
#endif
    for (; length - pos >= 4; ++pos)
        if (!memcmp(src + pos, "\0\0\0\1", 4)) return pos;
    return length;
}

// The host uses four-byte Annex B start codes. Core Media instead needs
// big-endian NAL lengths and an out-of-band format description. Removing
// SPS/PPS means this conversion can never grow beyond the input size.
// Non-keyframes allow dst == src. Keyframes require distinct storage
// because their parameter pointers still refer to the original input.
static bool convertFrame(const uint8_t *src, size_t length, bool keyframe,
                         uint8_t *dst, ParsedFrame *result) {
    static const uint8_t start[] = {0, 0, 0, 1};
    if (length < 5 || length > UINT32_MAX || memcmp(src, start, 4)) return false;
    *result = (ParsedFrame){0};
    size_t pos = 4;
    bool hasSlice = false;
    for (;;) {
        const size_t end = nextStart(src, length, pos);
        if (end <= pos + 1 || (src[pos] & 0x80)) return false;
        const size_t n = end - pos;
        const unsigned type = src[pos] & 31;
        if (type == 7 || type == 8) {
            if (!keyframe || n > UINT16_MAX) return false;
            result->parameters[type - 7] = src + pos;
            result->parameterLengths[type - 7] = n;
        } else if (type == 1 || type == 5 || type == 6) {
            if (type != 6) {
                if (keyframe != (type == 5)) return false;
                hasSlice = true;
            }
            uint8_t *out = dst + result->bytesWritten;
            out[0] = (uint8_t)(n >> 24);
            out[1] = (uint8_t)(n >> 16);
            out[2] = (uint8_t)(n >> 8);
            out[3] = (uint8_t)n;
            if (out + 4 != src + pos) memmove(out + 4, src + pos, n);
            result->bytesWritten += n + 4;
        }
        if (end == length) break;
        pos = end + 4;
    }
    return hasSlice && (!keyframe || (result->parameters[0] && result->parameters[1]));
}
