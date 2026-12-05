#include "../MGAudioDSP.h"

#include <assert.h>
#include <math.h>
#include <stdio.h>
#include <string.h>

#ifndef M_PI
#define M_PI 3.14159265358979323846
#endif

static void testPresets(void) {
    assert(MGEQPresetCount() == 15);
    for (int i = 0; i < MGEQPresetCount(); i++) {
        const char *name = MGEQPresetName(i);
        assert(name != NULL && name[0] != '\0');
    }
    assert(strcmp(MGEQPresetName(-1), "Flat") == 0);
    assert(strcmp(MGEQPresetName(99), "Flat") == 0);
    assert(fabsf(MGEQBandFrequency(0) - 32.0f) < 0.01f);
    assert(fabsf(MGEQBandFrequency(9) - 16000.0f) < 0.01f);
}

static void testNeutralPassthrough(void) {
    MGDSP dsp;
    memset(&dsp, 0, sizeof(dsp));
    MGDSPSettings neutral = {1.0f, 0.0f, 0};
    assert(MGDSPIsNeutral(neutral));
    MGDSPConfigure(&dsp, 48000, 2, neutral);
    assert(dsp.filterCount == 0);
    float left[128], right[128];
    for (int i = 0; i < 128; i++) {
        left[i] = 0.5f * sinf(0.1f * (float)i);
        right[i] = -0.5f * cosf(0.1f * (float)i);
    }
    float leftCopy[128], rightCopy[128];
    memcpy(leftCopy, left, sizeof(left));
    memcpy(rightCopy, right, sizeof(right));
    float *channels[2] = {left, right};
    MGDSPProcess(&dsp, channels, 128);
    for (int i = 0; i < 128; i++) {
        assert(fabsf(left[i] - leftCopy[i]) < 1e-6f);
        assert(fabsf(right[i] - rightCopy[i]) < 1e-6f);
    }
}

static void testResponsesAndPreamp(void) {
    MGDSP dsp;
    memset(&dsp, 0, sizeof(dsp));

    // Bass 12 dB should noticeably lift 60 Hz without killing headroom.
    MGDSPSettings heavyBass = {1.0f, 12.0f, 0};
    assert(!MGDSPIsNeutral(heavyBass));
    MGDSPConfigure(&dsp, 48000, 2, heavyBass);
    double r60 = MGDSPResponseDB(&dsp, 60.0);
    double r1k = MGDSPResponseDB(&dsp, 1000.0);
    assert(r60 > 10.0);
    assert(fabs(r1k) < 1.5);

    // Treble Boost (preset 2) raises 8 kHz by more than 5 dB.
    MGDSPSettings treble = {1.0f, 0.0f, 2};
    MGDSPConfigure(&dsp, 48000, 2, treble);
    assert(MGDSPResponseDB(&dsp, 8000.0) > 5.0);
    assert(fabs(MGDSPResponseDB(&dsp, 100.0)) < 0.5);

    // Preamp stays reasonable even on Bass Boost (preset 4) + 12 dB bass,
    // unlike the old globalGain that subtracted the sum of every band.
    MGDSPSettings maxBoost = {1.0f, 12.0f, 4};
    float preamp = MGDSPPreampDB(maxBoost, 48000);
    assert(preamp <= 0.0f);
    assert(preamp > -15.0f);
    float treblePreamp = MGDSPPreampDB(treble, 48000);
    assert(treblePreamp <= 0.0f && treblePreamp > -8.0f);
}

static void testLimiterBounds(void) {
    MGDSP dsp;
    memset(&dsp, 0, sizeof(dsp));
    MGDSPSettings maxBoost = {1.0f, 12.0f, 4};
    MGDSPConfigure(&dsp, 44100, 1, maxBoost);
    float samples[512];
    for (int i = 0; i < 512; i++) samples[i] = sinf((float)(2.0 * M_PI * 60.0 * i / 44100.0));
    float *channels[1] = {samples};
    MGDSPProcess(&dsp, channels, 512);
    for (int i = 0; i < 512; i++) {
        assert(isfinite(samples[i]));
        assert(fabsf(samples[i]) <= 1.0f);
    }
    assert(fabsf(MGDSPSoftLimit(0.5f) - 0.5f) < 1e-6f);
    assert(MGDSPSoftLimit(10.0f) <= 1.0f && MGDSPSoftLimit(10.0f) > 0.99f);
    assert(MGDSPSoftLimit(-10.0f) >= -1.0f && MGDSPSoftLimit(-10.0f) < -0.99f);
}

static void testResampler(void) {
    MGResampler r;
    assert(MGResamplerInit(&r, 2, 1024));
    float inL[64], inR[64];
    for (int i = 0; i < 64; i++) {
        inL[i] = (float)i;
        inR[i] = (float)(-i);
    }
    float *src[2] = {inL, inR};
    assert(MGResamplerAppend(&r, src, 64) == 64);

    // Rate 1 is identity.
    float outL[32], outR[32];
    float *dst[2] = {outL, outR};
    size_t got = MGResamplerRead(&r, dst, 32, 1.0);
    assert(got == 32);
    for (int i = 0; i < 32; i++) {
        assert(fabsf(outL[i] - (float)i) < 1e-5f);
        assert(fabsf(outR[i] - (float)(-i)) < 1e-5f);
    }

    // Rate 2 decimates by 2.
    MGResamplerReset(&r);
    size_t need = MGResamplerFramesNeeded(&r, 16, 2.0);
    assert(need >= 32 && need <= 36);
    assert(MGResamplerAppend(&r, src, 64) == 64);
    got = MGResamplerRead(&r, dst, 16, 2.0);
    assert(got == 16);
    for (int i = 0; i < 16; i++) {
        assert(fabsf(outL[i] - (float)(2 * i)) < 1e-5f);
        assert(fabsf(outR[i] - (float)(-2 * i)) < 1e-5f);
    }
    MGResamplerFree(&r);
}

static void testStabilityAndNaNRecovery(void) {
    MGDSP dsp;
    memset(&dsp, 0, sizeof(dsp));
    MGDSPConfigure(&dsp, 48000, 1, (MGDSPSettings){1.0f, 6.0f, 4});
    float buf[64];
    for (int i = 0; i < 64; i++) buf[i] = 0.25f * sinf(0.05f * (float)i);
    buf[10] = NAN;
    buf[11] = INFINITY;
    float *ch[1] = {buf};
    MGDSPProcess(&dsp, ch, 64);
    for (int i = 0; i < 64; i++) {
        assert(isfinite(buf[i]));
        assert(fabsf(buf[i]) <= 1.0f);
    }
    // Reconfiguring bass keeps existing EQ slot state intact.
    double prevSlot0 = dsp.state[0][0][0];
    MGDSPConfigure(&dsp, 48000, 1, (MGDSPSettings){1.0f, 9.0f, 4});
    assert(dsp.state[0][0][0] == prevSlot0);
}

int main(void) {
    testPresets();
    testNeutralPassthrough();
    testResponsesAndPreamp();
    testLimiterBounds();
    testResampler();
    testStabilityAndNaNRecovery();
    puts("audio_dsp_test: ok");
    return 0;
}
