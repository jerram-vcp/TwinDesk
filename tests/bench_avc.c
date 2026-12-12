// cc -O2 -std=c11 tests/bench_avc.c -o /tmp/bench_avc && /tmp/bench_avc
// Add -DREFERENCE='"/path/to/0.2/Receiver/AnnexB.h"' for a differential check.
#include "../Receiver/AnnexB.h"
#include <assert.h>
#include <stdio.h>
#include <stdlib.h>
#include <time.h>

#ifdef REFERENCE
#define ParsedFrame OldFrame
#define convertFrame oldConvert
#include REFERENCE
#undef convertFrame
#undef ParsedFrame
#endif

static void check(const uint8_t *src, size_t n, bool key) {
    uint8_t *dst = malloc(n), *copy = malloc(n);
    assert(dst && copy);
    ParsedFrame f;
    bool ok = convertFrame(src, n, key, dst, &f);
#ifdef REFERENCE
    OldFrame old;
    bool accepted = oldConvert(src, n, key, copy, &old);
    assert(ok == accepted);
    if (ok) {
        assert(f.bytesWritten == old.bytesWritten && !memcmp(copy, dst, f.bytesWritten));
        for (int i = 0; i < 2; ++i) {
            assert(f.parameters[i] == old.parameters[i]);
            assert(f.parameterLengths[i] == old.parameterLengths[i]);
        }
    }
#endif
    if (!key) {
        ParsedFrame inPlace;
        memcpy(copy, src, n);
        bool acceptedInPlace = convertFrame(copy, n, false, copy, &inPlace);
        assert(ok == acceptedInPlace);
        if (ok) assert(f.bytesWritten == inPlace.bytesWritten && !memcmp(copy, dst, f.bytesWritten));
    }
    free(copy);
    free(dst);
}

static void testBoundaries(void) {
    static const uint8_t prefix[] = {0,0,0,1,9,4,0,0,0,1,1,2};
    static const uint8_t suffix[] = {0,0,0,1,1,4,0,0,3,1,0,0,0,1,1,3};
    for (size_t position = sizeof prefix; position < 256; ++position) {
        size_t n = position + sizeof suffix;
        uint8_t *input = malloc(n);
        assert(input);
        // An ignored access-unit delimiter causes overlapping compaction.
        memcpy(input, prefix, sizeof prefix);
        memset(input + sizeof prefix, 0x88, position - sizeof prefix);
        memcpy(input + position, suffix, sizeof suffix);
        for (size_t end = position; end <= n; ++end) {
            assert(nextStart(input, end, sizeof prefix) == (end < position + 4 ? end : position));
            check(input, end, false);
        }
        free(input);
    }
    for (int i = 0; i < 50000; ++i) {
        size_t n = 4 + rand() % 1024;
        uint8_t *input = malloc(n);
        assert(input);
        memcpy(input, prefix, 4);
        for (size_t j = 4; j < n; ++j) input[j] = (uint8_t)(rand() % 5);
        check(input, n, i % 2);
        free(input);
    }
}

typedef bool (*Parser)(const uint8_t *, size_t, bool, uint8_t *, ParsedFrame *);
#ifdef REFERENCE
static bool v02(const uint8_t *src, size_t n, bool key, uint8_t *dst, ParsedFrame *frame) {
    OldFrame prior;
    if (!oldConvert(src, n, key, dst, &prior)) return false;
    frame->bytesWritten = prior.bytesWritten;
    return true;
}
#endif

// Include the identical input-buffer fill on each pass. Reuse preallocated
// buffers in both versions so allocator costs don't skew the comparison.
static volatile unsigned sink;
static void measure(const char *label, Parser parser, bool reuse, const uint8_t *src, size_t n) {
    uint8_t *input = malloc(n), *output = reuse ? input : malloc(n);
    assert(input && output);
    int repeats = (128 * 1024 * 1024) / n;
    clock_t start = clock();
    for (int i = 0; i < repeats; ++i) {
        ParsedFrame frame;
        memcpy(input, src, n);
        if (!parser(input, n, false, output, &frame)) abort();
        sink += output[i % frame.bytesWritten];
    }
    double elapsed = (double)(clock() - start) / CLOCKS_PER_SEC;
    printf("%-18s %4zu KiB frame   %7.2f us/frame\n", label, n / 1024, elapsed * 1e6 / repeats);
    if (!reuse) free(output);
    free(input);
}

int main(void) {
    testBoundaries();
    puts("Boundary, truncation and random cases passed");
    for (size_t n = 8192; n <= 524288; n *= 8) {
        uint8_t *src = malloc(n);
        assert(src);
        for (size_t j = 0; j < n; ++j) src[j] = (uint8_t)rand();
        for (size_t j = 0; j < n; j += 8192) memcpy(src + j, "\0\0\0\1\x41", 5);
        check(src, n, false);
#ifdef REFERENCE
        measure("0.2", v02, false, src, n);
#endif
        measure("current in-place", convertFrame, true, src, n);
        free(src);
    }
    return 0;
}
