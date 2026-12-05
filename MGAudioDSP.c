#include "MGAudioDSP.h"

#include <math.h>
#include <stdlib.h>
#include <string.h>

#ifndef M_PI
#define M_PI 3.14159265358979323846
#endif

static const float MGBandFrequencies[MG_EQ_BANDS] = {32, 64, 125, 250, 500, 1000, 2000, 4000, 8000, 16000};

typedef struct {
    const char *name;
    float gains[MG_EQ_BANDS];
} MGEQPreset;

static const MGEQPreset MGPresets[] = {
    {"Flat", {0, 0, 0, 0, 0, 0, 0, 0, 0, 0}},
    {"Vocal Boost", {-3, -3, -2, 0, 2, 4, 5, 4, 2, 0}},
    {"Treble Boost", {0, 0, 0, 0, 0, 1, 3, 5, 7, 8}},
    {"Treble Reducer", {0, 0, 0, 0, 0, 0, -2, -4, -6, -8}},
    {"Bass Boost", {7, 6, 5, 2, 0, 0, 0, 0, 0, 0}},
    {"Bass Reducer", {-8, -7, -5, -2, 0, 0, 0, 0, 0, 0}},
    {"V-Shape", {6, 5, 3, 0, -2, -3, -1, 2, 4, 6}},
    {"Warm / Acoustic", {2, 3, 3, 2, 1, 0, -1, -2, -1, 0}},
    {"Spoken Word", {-6, -5, -3, -1, 1, 3, 5, 3, -1, -3}},
    {"Hip-Hop", {6, 5, 3, 1, -1, -1, 1, 1, 2, 3}},
    {"Electronic", {5, 4, 1, 0, -2, 1, 0, 2, 4, 5}},
    {"Rock", {4, 3, 2, 0, -1, -1, 1, 3, 4, 4}},
    {"Pop", {-1, 0, 2, 3, 4, 3, 1, 0, 1, 1}},
    {"Loudness", {5, 4, 1, 0, -1, 0, 0, 1, 3, 5}},
    {"Late Night", {3, 2, 1, 0, 1, 2, 2, 0, -2, -4}},
};

#define MG_PRESET_COUNT ((int)(sizeof(MGPresets) / sizeof(MGPresets[0])))

int MGEQPresetCount(void) { return MG_PRESET_COUNT; }

const char *MGEQPresetName(int preset) {
    if (preset < 0 || preset >= MG_PRESET_COUNT) return MGPresets[0].name;
    return MGPresets[preset].name;
}

float MGEQBandFrequency(int band) {
    if (band < 0 || band >= MG_EQ_BANDS) return 0;
    return MGBandFrequencies[band];
}

float MGEQPresetGain(int preset, int band) {
    if (preset < 0 || preset >= MG_PRESET_COUNT || band < 0 || band >= MG_EQ_BANDS) return 0;
    return MGPresets[preset].gains[band];
}

MGDSPSettings MGDSPNormalize(MGDSPSettings settings) {
    if (!isfinite(settings.rate) || settings.rate <= 0) settings.rate = 1;
    if (settings.rate < 0.5f) settings.rate = 0.5f;
    if (settings.rate > 2.0f) settings.rate = 2.0f;
    if (!isfinite(settings.bass)) settings.bass = 0;
    if (settings.bass < 0) settings.bass = 0;
    if (settings.bass > 12) settings.bass = 12;
    if (settings.eq < 0 || settings.eq >= MG_PRESET_COUNT) settings.eq = 0;
    return settings;
}

bool MGDSPIsNeutral(MGDSPSettings settings) {
    settings = MGDSPNormalize(settings);
    return fabsf(settings.rate - 1.0f) < 0.001f && settings.bass < 0.05f && settings.eq == 0;
}

void MGDSPBassFilters(float bass, float frequencies[3], float gains[3], float bandwidths[3]) {
    if (!isfinite(bass) || bass < 0) bass = 0;
    if (bass > 12) bass = 12;
    // Index 0 is a low shelf; 1 and 2 are peaking filters. Bandwidths are in octaves.
    frequencies[0] = 105;
    gains[0] = bass;
    bandwidths[0] = 1.9f; // shelf slope S = 1 (bandwidth unused by shelves)
    frequencies[1] = 60;
    gains[1] = 0.4f * bass;
    bandwidths[1] = 1.6f;
    frequencies[2] = 250;
    gains[2] = -0.15f * bass;
    bandwidths[2] = 1.39f;
}

static double MGQForBandwidth(double octaves) {
    double value = 2.0 * sinh(log(2.0) / 2.0 * octaves);
    return value > 0 ? 1.0 / value : 1.0;
}

static MGBiquad MGPeaking(double fs, double frequency, double gain, double q) {
    double A = pow(10.0, gain / 40.0);
    double w0 = 2.0 * M_PI * frequency / fs;
    double alpha = sin(w0) / (2.0 * q);
    double c = cos(w0);
    double a0 = 1.0 + alpha / A;
    MGBiquad f;
    f.b0 = (1.0 + alpha * A) / a0;
    f.b1 = (-2.0 * c) / a0;
    f.b2 = (1.0 - alpha * A) / a0;
    f.a1 = (-2.0 * c) / a0;
    f.a2 = (1.0 - alpha / A) / a0;
    return f;
}

static MGBiquad MGLowShelf(double fs, double frequency, double gain) {
    double A = pow(10.0, gain / 40.0);
    double w0 = 2.0 * M_PI * frequency / fs;
    double c = cos(w0);
    double alpha = sin(w0) / 2.0 * sqrt(2.0); // S = 1
    double s = 2.0 * sqrt(A) * alpha;
    double a0 = (A + 1) + (A - 1) * c + s;
    MGBiquad f;
    f.b0 = A * ((A + 1) - (A - 1) * c + s) / a0;
    f.b1 = 2 * A * ((A - 1) - (A + 1) * c) / a0;
    f.b2 = A * ((A + 1) - (A - 1) * c - s) / a0;
    f.a1 = -2 * ((A - 1) + (A + 1) * c) / a0;
    f.a2 = ((A + 1) + (A - 1) * c - s) / a0;
    return f;
}

static int MGBuildFilters(MGBiquad filters[MG_DSP_FILTERS], bool active[MG_DSP_FILTERS], double fs, MGDSPSettings settings) {
    int count = 0;
    double nyquistLimit = 0.45 * fs;
    for (int band = 0; band < MG_EQ_BANDS; band++) {
        double gain = MGPresets[settings.eq].gains[band];
        double frequency = MGBandFrequencies[band];
        if (fabs(gain) < 0.01 || frequency >= nyquistLimit) {
            active[band] = false;
            memset(&filters[band], 0, sizeof(MGBiquad));
            continue;
        }
        filters[band] = MGPeaking(fs, frequency, gain, MGQForBandwidth(1.0));
        active[band] = true;
        count++;
    }
    float frequencies[3], gains[3], bandwidths[3];
    MGDSPBassFilters(settings.bass, frequencies, gains, bandwidths);
    for (int i = 0; i < 3; i++) {
        int slot = MG_EQ_BANDS + i;
        if (fabsf(gains[i]) < 0.01f || frequencies[i] >= nyquistLimit) {
            active[slot] = false;
            memset(&filters[slot], 0, sizeof(MGBiquad));
            continue;
        }
        filters[slot] = i == 0 ? MGLowShelf(fs, frequencies[i], gains[i])
                               : MGPeaking(fs, frequencies[i], gains[i], MGQForBandwidth(bandwidths[i]));
        active[slot] = true;
        count++;
    }
    return count;
}

static double MGCascadeResponseDB(const MGBiquad filters[MG_DSP_FILTERS], const bool active[MG_DSP_FILTERS], double fs, double frequency) {
    double w = 2.0 * M_PI * frequency / fs;
    double c1 = cos(w), s1 = sin(w), c2 = cos(2 * w), s2 = sin(2 * w);
    double magnitude = 1.0;
    for (int i = 0; i < MG_DSP_FILTERS; i++) {
        if (!active[i]) continue;
        const MGBiquad *f = &filters[i];
        double nr = f->b0 + f->b1 * c1 + f->b2 * c2, ni = -(f->b1 * s1 + f->b2 * s2);
        double dr = 1.0 + f->a1 * c1 + f->a2 * c2, di = -(f->a1 * s1 + f->a2 * s2);
        double den = dr * dr + di * di;
        if (den <= 0) continue;
        magnitude *= sqrt((nr * nr + ni * ni) / den);
    }
    return 20.0 * log10(magnitude > 1e-12 ? magnitude : 1e-12);
}

static float MGPreampForFilters(const MGBiquad filters[MG_DSP_FILTERS], const bool active[MG_DSP_FILTERS], int activeCount, double fs) {
    if (activeCount == 0) return 0;
    double top = fmin(20000.0, 0.45 * fs);
    double maxDB = 0;
    for (int i = 0; i < 96; i++) {
        double frequency = 20.0 * pow(top / 20.0, i / 95.0);
        double response = MGCascadeResponseDB(filters, active, fs, frequency);
        if (response > maxDB) maxDB = response;
    }
    double compensation = 0.72 * maxDB - 1.2;
    if (compensation > 12.0) compensation = 12.0;
    return compensation > 0 ? (float)-compensation : 0.0f;
}

float MGDSPPreampDB(MGDSPSettings settings, double sampleRate) {
    if (!(sampleRate > 1000)) sampleRate = 44100;
    settings = MGDSPNormalize(settings);
    MGBiquad filters[MG_DSP_FILTERS];
    bool active[MG_DSP_FILTERS];
    int count = MGBuildFilters(filters, active, sampleRate, settings);
    return MGPreampForFilters(filters, active, count, sampleRate);
}

void MGDSPConfigure(MGDSP *dsp, double sampleRate, int channels, MGDSPSettings settings) {
    if (!dsp) return;
    if (!(sampleRate > 1000)) sampleRate = 44100;
    if (channels < 1) channels = 1;
    if (channels > MG_DSP_MAX_CHANNELS) channels = MG_DSP_MAX_CHANNELS;
    settings = MGDSPNormalize(settings);
    bool layoutChanged = !dsp->configured || dsp->channels != channels || fabs(dsp->sampleRate - sampleRate) > 1.0;
    MGBiquad filters[MG_DSP_FILTERS];
    bool active[MG_DSP_FILTERS];
    int count = MGBuildFilters(filters, active, sampleRate, settings);
    if (layoutChanged) {
        memset(dsp->state, 0, sizeof(dsp->state));
    } else {
        // Keep filter memory intact for bands that remain active; only reset newly enabled slots.
        for (int f = 0; f < MG_DSP_FILTERS; f++) {
            if (active[f] && !dsp->filterActive[f]) {
                for (int ch = 0; ch < MG_DSP_MAX_CHANNELS; ch++) {
                    dsp->state[ch][f][0] = 0;
                    dsp->state[ch][f][1] = 0;
                }
            }
        }
    }
    memcpy(dsp->filters, filters, sizeof(filters));
    memcpy(dsp->filterActive, active, sizeof(active));
    dsp->filterCount = count;
    dsp->sampleRate = sampleRate;
    dsp->channels = channels;
    dsp->settings = settings;
    dsp->preamp = (float)pow(10.0, MGPreampForFilters(filters, active, count, sampleRate) / 20.0);
    dsp->configured = true;
}

void MGDSPReset(MGDSP *dsp) {
    if (dsp) memset(dsp->state, 0, sizeof(dsp->state));
}

double MGDSPResponseDB(const MGDSP *dsp, double frequency) {
    if (!dsp || !dsp->configured) return 0;
    return MGCascadeResponseDB(dsp->filters, dsp->filterActive, dsp->sampleRate, frequency);
}

float MGDSPSoftLimit(float sample) {
    float magnitude = fabsf(sample);
    if (!(magnitude > 0.8f)) return isfinite(sample) ? sample : 0.0f;
    float limited = 0.8f + 0.2f * tanhf((magnitude - 0.8f) / 0.2f);
    return sample < 0 ? -limited : limited;
}

void MGDSPProcess(MGDSP *dsp, float *const *channels, size_t frames) {
    if (!dsp || !dsp->configured || !channels || dsp->filterCount == 0) return;
    float preamp = dsp->preamp;
    int activeSlots[MG_DSP_FILTERS];
    int activeCount = 0;
    for (int f = 0; f < MG_DSP_FILTERS; f++) {
        if (dsp->filterActive[f]) activeSlots[activeCount++] = f;
    }
    if (activeCount == 0) return;
    for (int ch = 0; ch < dsp->channels; ch++) {
        float *samples = channels[ch];
        if (!samples) continue;
        double (*state)[2] = dsp->state[ch];
        for (size_t i = 0; i < frames; i++) {
            double x = samples[i];
            if (!isfinite(x)) x = 0.0;
            for (int k = 0; k < activeCount; k++) {
                int f = activeSlots[k];
                const MGBiquad *q = &dsp->filters[f];
                double y = q->b0 * x + state[f][0];
                state[f][0] = q->b1 * x - q->a1 * y + state[f][1];
                state[f][1] = q->b2 * x - q->a2 * y;
                x = y;
            }
            samples[i] = MGDSPSoftLimit((float)x * preamp);
        }
        // Flush denormals and recover from any non-finite state.
        for (int k = 0; k < activeCount; k++) {
            int f = activeSlots[k];
            for (int j = 0; j < 2; j++) {
                double v = state[f][j];
                if (!isfinite(v) || fabs(v) < 1e-25) state[f][j] = 0;
            }
        }
    }
}

bool MGResamplerInit(MGResampler *resampler, int channels, size_t capacity) {
    if (!resampler || channels < 1 || capacity < 4) return false;
    memset(resampler, 0, sizeof(*resampler));
    resampler->data = calloc((size_t)channels * capacity, sizeof(float));
    if (!resampler->data) return false;
    resampler->channels = channels;
    resampler->capacity = capacity;
    return true;
}

void MGResamplerFree(MGResampler *resampler) {
    if (!resampler) return;
    free(resampler->data);
    memset(resampler, 0, sizeof(*resampler));
}

void MGResamplerReset(MGResampler *resampler) {
    if (!resampler) return;
    resampler->count = 0;
    resampler->position = 0;
}

size_t MGResamplerFramesNeeded(const MGResampler *resampler, size_t outFrames, double rate) {
    if (!resampler || outFrames == 0) return 0;
    if (!(rate > 0)) rate = 1;
    double last = resampler->position + (double)(outFrames - 1) * rate;
    size_t need = (size_t)ceil(last) + 2;
    return need > resampler->count ? need - resampler->count : 0;
}

size_t MGResamplerAppend(MGResampler *resampler, float *const *source, size_t frames) {
    if (!resampler || !resampler->data || !source) return 0;
    size_t room = resampler->capacity - resampler->count;
    if (frames > room) frames = room;
    for (int c = 0; c < resampler->channels; c++) {
        float *destination = resampler->data + (size_t)c * resampler->capacity + resampler->count;
        if (source[c]) memcpy(destination, source[c], frames * sizeof(float));
        else memset(destination, 0, frames * sizeof(float));
    }
    resampler->count += frames;
    return frames;
}

bool MGResamplerReserve(MGResampler *resampler, size_t frames, float **destination) {
    if (!resampler || !resampler->data || !destination) return false;
    if (resampler->count + frames > resampler->capacity) return false;
    for (int c = 0; c < resampler->channels; c++)
        destination[c] = resampler->data + (size_t)c * resampler->capacity + resampler->count;
    return true;
}

void MGResamplerCommit(MGResampler *resampler, size_t frames) {
    if (!resampler) return;
    if (resampler->count + frames > resampler->capacity) frames = resampler->capacity - resampler->count;
    resampler->count += frames;
}

size_t MGResamplerRead(MGResampler *resampler, float *const *destination, size_t outFrames, double rate) {
    if (!resampler || !resampler->data || !destination) return 0;
    if (!(rate > 0)) rate = 1;
    size_t produced = 0;
    double position = resampler->position;
    while (produced < outFrames) {
        size_t index = (size_t)position;
        if (index + 1 >= resampler->count) break;
        float fraction = (float)(position - (double)index);
        for (int c = 0; c < resampler->channels; c++) {
            const float *channel = resampler->data + (size_t)c * resampler->capacity;
            float a = channel[index], b = channel[index + 1];
            if (destination[c]) destination[c][produced] = a + (b - a) * fraction;
        }
        produced++;
        position += rate;
    }
    size_t drop = (size_t)position;
    if (drop > resampler->count) drop = resampler->count;
    if (drop > 0) {
        size_t remaining = resampler->count - drop;
        for (int c = 0; c < resampler->channels; c++) {
            float *channel = resampler->data + (size_t)c * resampler->capacity;
            memmove(channel, channel + drop, remaining * sizeof(float));
        }
        resampler->count = remaining;
        position -= (double)drop;
    }
    resampler->position = position;
    return produced;
}
