#pragma once
#include <stdbool.h>
#include <stddef.h>

// Shared, allocation-free audio processing used by both the local player and
// the live Spotify stream taps. Everything here is plain C so it can be unit
// tested off-device and run safely on real-time audio threads.

#define MG_EQ_BANDS 10
#define MG_DSP_MAX_CHANNELS 8
#define MG_DSP_FILTERS (MG_EQ_BANDS + 3)

int MGEQPresetCount(void);
const char *MGEQPresetName(int preset);
float MGEQBandFrequency(int band);
float MGEQPresetGain(int preset, int band); // dB

typedef struct { float rate, bass; int eq; } MGDSPSettings;
typedef struct { double b0, b1, b2, a1, a2; } MGBiquad;

typedef struct {
    double sampleRate;
    int channels, filterCount;
    MGDSPSettings settings;
    MGBiquad filters[MG_DSP_FILTERS];
    bool filterActive[MG_DSP_FILTERS];
    double state[MG_DSP_MAX_CHANNELS][MG_DSP_FILTERS][2];
    float preamp; // linear gain applied after filtering
    bool configured;
} MGDSP;

MGDSPSettings MGDSPNormalize(MGDSPSettings settings);
bool MGDSPIsNeutral(MGDSPSettings settings);
// Bass is realised as a low shelf, a punch peak and a small mud cut.
void MGDSPBassFilters(float bass, float frequencies[3], float gains[3], float bandwidths[3]);
// Headroom compensation in dB (<= 0). Only part of the boost is compensated;
// the soft limiter catches the rest so effects do not just make songs quieter.
float MGDSPPreampDB(MGDSPSettings settings, double sampleRate);
// Reconfigures coefficients. Filter memory survives unless the layout changes.
void MGDSPConfigure(MGDSP *dsp, double sampleRate, int channels, MGDSPSettings settings);
void MGDSPReset(MGDSP *dsp);
// Magnitude response of the filter cascade (excluding preamp) in dB.
double MGDSPResponseDB(const MGDSP *dsp, double frequency);
// In-place processing of planar float channels, including preamp and soft limiting.
void MGDSPProcess(MGDSP *dsp, float *const *channels, size_t frames);
float MGDSPSoftLimit(float sample);

// Linear-interpolating varispeed for pull-model render callbacks. Like
// AVAudioUnitVarispeed, rate changes both tempo and pitch.
typedef struct {
    int channels;
    size_t capacity, count;
    double position;
    float *data; // planar: channel c lives at data + c * capacity
} MGResampler;

bool MGResamplerInit(MGResampler *resampler, int channels, size_t capacity);
void MGResamplerFree(MGResampler *resampler);
void MGResamplerReset(MGResampler *resampler);
// Input frames that must still be appended before `outFrames` can be produced.
size_t MGResamplerFramesNeeded(const MGResampler *resampler, size_t outFrames, double rate);
size_t MGResamplerAppend(MGResampler *resampler, float *const *source, size_t frames);
// Writable planar destination for appending `frames` frames directly. NULL if full.
bool MGResamplerReserve(MGResampler *resampler, size_t frames, float **destination);
void MGResamplerCommit(MGResampler *resampler, size_t frames);
size_t MGResamplerRead(MGResampler *resampler, float *const *destination, size_t outFrames, double rate);
