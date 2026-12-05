#import "MGStreamEffects.h"

#import "MGAudioDSP.h"
#import "MGOfflineCapture.h"
#import "MGRebind.h"
#import "MGSettings.h"
#import "MGSongPlayer.h"
#import "MGSongStore.h"

#import <AVFoundation/AVFoundation.h>
#import <AudioToolbox/AudioToolbox.h>
#import <MediaPlayer/MediaPlayer.h>
#import <Network/Network.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <pthread.h>
#import <stdatomic.h>
#include <math.h>
#include <stdlib.h>
#include <string.h>

#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"

#define MG_TAP_SCRATCH_FRAMES 8192
#define MG_TAP_RESAMPLER_CAPACITY 32768

typedef struct {
    _Atomic uint32_t seq;
    MGDSPSettings settings;
    bool muted;
    bool bypass;
} MGStreamControl;

static MGStreamControl MGControl = {
    .settings = {1.0f, 0.0f, 0},
    .muted = false,
    .bypass = true,
};

// 0 = none, 1 = AudioUnit/AUGraph, 2 = AudioQueue, 3 = AVAudioEngine
static _Atomic int MGActiveBackend = 0;

// Direct silent capture sink (clean pre-DSP audio handed off from audio taps).
static pthread_mutex_t MGCaptureSinkLock = PTHREAD_MUTEX_INITIALIZER;
static MGStreamCaptureSink MGCaptureSinkFn = NULL;
static void *MGCaptureSinkCtx = NULL;
static _Atomic bool MGCaptureSinkActive = false;
static _Atomic bool MGCaptureMuteSpeakers = false;

BOOL MGStreamTapAvailable(void) {
    int backend = atomic_load_explicit(&MGActiveBackend, memory_order_relaxed);
    return backend == 1 || backend == 2;
}

void MGStreamSetCaptureSink(MGStreamCaptureSink sink, void *ctx, BOOL muteSpeakers) {
    pthread_mutex_lock(&MGCaptureSinkLock);
    MGCaptureSinkFn = sink;
    MGCaptureSinkCtx = ctx;
    atomic_store_explicit(&MGCaptureSinkActive, sink != NULL, memory_order_release);
    atomic_store_explicit(&MGCaptureMuteSpeakers, (sink != NULL && muteSpeakers) ? true : false, memory_order_release);
    pthread_mutex_unlock(&MGCaptureSinkLock);
}

static void MGDeliverCaptureFrames(float *const *planar, int channels, double sampleRate, size_t frames) {
    if (!atomic_load_explicit(&MGCaptureSinkActive, memory_order_acquire)) return;
    if (pthread_mutex_trylock(&MGCaptureSinkLock) != 0) return;
    MGStreamCaptureSink fn = MGCaptureSinkFn;
    void *ctx = MGCaptureSinkCtx;
    if (fn && planar && frames > 0) fn(ctx, planar, channels, sampleRate, frames);
    pthread_mutex_unlock(&MGCaptureSinkLock);
}

static void MGWriteControl(MGDSPSettings settings, bool muted, bool bypass) {
    settings = MGDSPNormalize(settings);
    uint32_t s = atomic_load_explicit(&MGControl.seq, memory_order_relaxed);
    atomic_store_explicit(&MGControl.seq, s + 1, memory_order_release);
    MGControl.settings = settings;
    MGControl.muted = muted;
    MGControl.bypass = bypass;
    atomic_store_explicit(&MGControl.seq, s + 2, memory_order_release);
}

static bool MGReadControl(MGDSPSettings *outSettings, bool *outMuted, bool *outBypass) {
    for (int tries = 0; tries < 64; tries++) {
        uint32_t s1 = atomic_load_explicit(&MGControl.seq, memory_order_acquire);
        if (s1 & 1u) continue;
        MGDSPSettings st = MGControl.settings;
        bool muted = MGControl.muted;
        bool bypass = MGControl.bypass;
        uint32_t s2 = atomic_load_explicit(&MGControl.seq, memory_order_acquire);
        if (s1 == s2) {
            *outSettings = st;
            *outMuted = muted;
            *outBypass = bypass;
            return true;
        }
    }
    return false;
}

static bool MGFormatSupported(const AudioStreamBasicDescription *fmt, bool *outIsFloat, bool *outInterleaved) {
    if (!fmt || fmt->mFormatID != kAudioFormatLinearPCM) return false;
    if (!(fmt->mSampleRate > 1000.0)) return false;
    if (fmt->mChannelsPerFrame < 1 || fmt->mChannelsPerFrame > MG_DSP_MAX_CHANNELS) return false;
    bool isFloat = (fmt->mFormatFlags & kAudioFormatFlagIsFloat) != 0 && fmt->mBitsPerChannel == 32;
    bool isInt16 = (fmt->mFormatFlags & kAudioFormatFlagIsSignedInteger) != 0 && fmt->mBitsPerChannel == 16;
    if (!isFloat && !isInt16) return false;
    bool nonInterleaved = (fmt->mFormatFlags & kAudioFormatFlagIsNonInterleaved) != 0;
    *outIsFloat = isFloat;
    *outInterleaved = !nonInterleaved;
    return true;
}

static void MGZeroBufferList(AudioBufferList *abl) {
    if (!abl) return;
    for (UInt32 i = 0; i < abl->mNumberBuffers; i++) {
        if (abl->mBuffers[i].mData && abl->mBuffers[i].mDataByteSize) {
            memset(abl->mBuffers[i].mData, 0, abl->mBuffers[i].mDataByteSize);
        }
    }
}

static bool MGUnpackBufferList(const AudioBufferList *abl,
                               int channels,
                               size_t frames,
                               bool isFloat,
                               bool interleaved,
                               float *const *dst) {
    if (!abl || channels < 1 || channels > MG_DSP_MAX_CHANNELS) return false;
    if (interleaved) {
        if (abl->mNumberBuffers < 1 || !abl->mBuffers[0].mData) return false;
        size_t needBytes = frames * (size_t)channels * (isFloat ? sizeof(float) : sizeof(int16_t));
        if (abl->mBuffers[0].mDataByteSize < needBytes) return false;
        if (isFloat) {
            const float *src = (const float *)abl->mBuffers[0].mData;
            for (size_t i = 0; i < frames; i++) {
                const float *frame = src + i * (size_t)channels;
                for (int c = 0; c < channels; c++) dst[c][i] = frame[c];
            }
        } else {
            const int16_t *src = (const int16_t *)abl->mBuffers[0].mData;
            const float scale = 1.0f / 32768.0f;
            for (size_t i = 0; i < frames; i++) {
                const int16_t *frame = src + i * (size_t)channels;
                for (int c = 0; c < channels; c++) dst[c][i] = (float)frame[c] * scale;
            }
        }
        return true;
    }
    if ((int)abl->mNumberBuffers < channels) return false;
    size_t needBytes = frames * (isFloat ? sizeof(float) : sizeof(int16_t));
    for (int c = 0; c < channels; c++) {
        if (!abl->mBuffers[c].mData || abl->mBuffers[c].mDataByteSize < needBytes) return false;
        if (isFloat) {
            memcpy(dst[c], abl->mBuffers[c].mData, needBytes);
        } else {
            const int16_t *src = (const int16_t *)abl->mBuffers[c].mData;
            const float scale = 1.0f / 32768.0f;
            for (size_t i = 0; i < frames; i++) dst[c][i] = (float)src[i] * scale;
        }
    }
    return true;
}

static void MGPackBufferList(AudioBufferList *abl,
                             int channels,
                             size_t frames,
                             bool isFloat,
                             bool interleaved,
                             float *const *src) {
    if (!abl || channels < 1 || channels > MG_DSP_MAX_CHANNELS) return;
    if (interleaved) {
        if (abl->mNumberBuffers < 1 || !abl->mBuffers[0].mData) return;
        if (isFloat) {
            float *dst = (float *)abl->mBuffers[0].mData;
            for (size_t i = 0; i < frames; i++) {
                float *frame = dst + i * (size_t)channels;
                for (int c = 0; c < channels; c++) frame[c] = src[c][i];
            }
        } else {
            int16_t *dst = (int16_t *)abl->mBuffers[0].mData;
            for (size_t i = 0; i < frames; i++) {
                int16_t *frame = dst + i * (size_t)channels;
                for (int c = 0; c < channels; c++) {
                    float s = MGDSPSoftLimit(src[c][i]) * 32767.0f;
                    if (s > 32767.0f) s = 32767.0f;
                    else if (s < -32768.0f) s = -32768.0f;
                    frame[c] = (int16_t)lrintf(s);
                }
            }
        }
        return;
    }
    for (int c = 0; c < channels && c < (int)abl->mNumberBuffers; c++) {
        if (!abl->mBuffers[c].mData) continue;
        if (isFloat) {
            memcpy(abl->mBuffers[c].mData, src[c], frames * sizeof(float));
        } else {
            int16_t *dst = (int16_t *)abl->mBuffers[c].mData;
            for (size_t i = 0; i < frames; i++) {
                float s = MGDSPSoftLimit(src[c][i]) * 32767.0f;
                if (s > 32767.0f) s = 32767.0f;
                else if (s < -32768.0f) s = -32768.0f;
                dst[i] = (int16_t)lrintf(s);
            }
        }
    }
}

static bool MGSettingsMatch(MGDSPSettings a, MGDSPSettings b) {
    return a.eq == b.eq && fabsf(a.bass - b.bass) < 0.01f && fabsf(a.rate - b.rate) < 0.0005f;
}

#pragma mark - AudioUnit & AUGraph Render Tap

typedef struct {
    UInt32 mNumberBuffers;
    AudioBuffer mBuffers[MG_DSP_MAX_CHANNELS];
} MGPullBufferList;

typedef struct MGAUTap {
    AudioUnit unit;
    AudioUnitElement bus;
    AUGraph graph;
    AUNode node;
    AURenderCallback origProc;
    void *origRefCon;
    AudioStreamBasicDescription format;
    atomic_bool formatValid;
    MGDSP dsp;
    MGResampler resampler;
    float *scratchStorage;
    float *scratch[MG_DSP_MAX_CHANNELS];
    float *pullStorage;
    float *pullBuf[MG_DSP_MAX_CHANNELS];
    uint8_t *pullRaw;
    double pullSampleTime;
    bool pullTimeValid;
    MGDSPSettings lastSettings;
    bool lastMuted;
    bool lastBypass;
    bool hasControl;
    struct MGAUTap *next;
} MGAUTap;

static _Thread_local int MGTapRenderDepth = 0;
static pthread_mutex_t MGAUTapLock = PTHREAD_MUTEX_INITIALIZER;
static MGAUTap *MGAUTapList = NULL;

static OSStatus (*MGOrigAudioUnitSetProperty)(AudioUnit, AudioUnitPropertyID, AudioUnitScope, AudioUnitElement, const void *, UInt32) = NULL;
static OSStatus (*MGOrigAudioOutputUnitStart)(AudioUnit) = NULL;
static OSStatus (*MGOrigAUGraphSetNodeInputCallback)(AUGraph, AUNode, UInt32, const AURenderCallbackStruct *) = NULL;

static MGAUTap *MGAUTapCreate(AudioUnit unit, AudioUnitElement bus, AUGraph graph, AUNode node, AURenderCallback proc, void *refCon) {
    MGAUTap *tap = calloc(1, sizeof(MGAUTap));
    if (!tap) return NULL;
    tap->scratchStorage = calloc((size_t)MG_DSP_MAX_CHANNELS * MG_TAP_SCRATCH_FRAMES, sizeof(float));
    tap->pullStorage = calloc((size_t)MG_DSP_MAX_CHANNELS * MG_TAP_SCRATCH_FRAMES, sizeof(float));
    tap->pullRaw = calloc((size_t)MG_DSP_MAX_CHANNELS * MG_TAP_SCRATCH_FRAMES, sizeof(float));
    if (!tap->scratchStorage || !tap->pullStorage || !tap->pullRaw ||
        !MGResamplerInit(&tap->resampler, MG_DSP_MAX_CHANNELS, MG_TAP_RESAMPLER_CAPACITY)) {
        free(tap->scratchStorage);
        free(tap->pullStorage);
        free(tap->pullRaw);
        MGResamplerFree(&tap->resampler);
        free(tap);
        return NULL;
    }
    for (int c = 0; c < MG_DSP_MAX_CHANNELS; c++) {
        tap->scratch[c] = tap->scratchStorage + (size_t)c * MG_TAP_SCRATCH_FRAMES;
        tap->pullBuf[c] = tap->pullStorage + (size_t)c * MG_TAP_SCRATCH_FRAMES;
    }
    tap->unit = unit;
    tap->bus = bus;
    tap->graph = graph;
    tap->node = node;
    tap->origProc = proc;
    tap->origRefCon = refCon;
    atomic_init(&tap->formatValid, false);
    return tap;
}

static bool MGAUIsTapped(AudioUnit unit, AudioUnitElement bus) {
    pthread_mutex_lock(&MGAUTapLock);
    bool found = false;
    for (MGAUTap *cur = MGAUTapList; cur; cur = cur->next) {
        if (cur->unit == unit && cur->bus == bus) { found = true; break; }
    }
    pthread_mutex_unlock(&MGAUTapLock);
    return found;
}

static void MGAURegisterTap(MGAUTap *tap) {
    pthread_mutex_lock(&MGAUTapLock);
    MGAUTap **cursor = &MGAUTapList;
    while (*cursor) {
        MGAUTap *cur = *cursor;
        bool same = (tap->unit && cur->unit == tap->unit && cur->bus == tap->bus) ||
                    (tap->graph && cur->graph == tap->graph && cur->node == tap->node && cur->bus == tap->bus);
        if (same) {
            *cursor = cur->next;
            continue;
        }
        cursor = &cur->next;
    }
    tap->next = MGAUTapList;
    MGAUTapList = tap;
    pthread_mutex_unlock(&MGAUTapLock);
}

static void MGAUInvalidateFormat(AudioUnit unit, AudioUnitElement bus) {
    pthread_mutex_lock(&MGAUTapLock);
    for (MGAUTap *cur = MGAUTapList; cur; cur = cur->next) {
        if (cur->unit == unit && cur->bus == bus) {
            atomic_store_explicit(&cur->formatValid, false, memory_order_release);
        }
    }
    pthread_mutex_unlock(&MGAUTapLock);
}

static bool MGAUTapLoadFormat(MGAUTap *tap) {
    if (atomic_load_explicit(&tap->formatValid, memory_order_acquire)) return true;
    if (!tap->unit && tap->graph) {
        AudioUnit resolved = NULL;
        if (AUGraphNodeInfo(tap->graph, tap->node, NULL, &resolved) == noErr && resolved) {
            tap->unit = resolved;
        }
    }
    if (!tap->unit) return false;
    AudioStreamBasicDescription fmt;
    UInt32 size = sizeof(fmt);
    memset(&fmt, 0, sizeof(fmt));
    OSStatus err = AudioUnitGetProperty(tap->unit, kAudioUnitProperty_StreamFormat,
                                        kAudioUnitScope_Input, tap->bus, &fmt, &size);
    if (err != noErr) return false;
    tap->format = fmt;
    atomic_store_explicit(&tap->formatValid, true, memory_order_release);
    return true;
}

static OSStatus MGTapRenderInner(MGAUTap *tap,
                                 AudioUnitRenderActionFlags *ioActionFlags,
                                 const AudioTimeStamp *inTimeStamp,
                                 UInt32 inBusNumber,
                                 UInt32 inNumberFrames,
                                 AudioBufferList *ioData) {
    atomic_store_explicit(&MGActiveBackend, 1, memory_order_relaxed);

    MGDSPSettings settings = tap->hasControl ? tap->lastSettings : (MGDSPSettings){1.0f, 0.0f, 0};
    bool muted = tap->hasControl ? tap->lastMuted : false;
    bool bypass = tap->hasControl ? tap->lastBypass : true;
    if (MGReadControl(&settings, &muted, &bypass)) {
        tap->lastSettings = settings;
        tap->lastMuted = muted;
        tap->lastBypass = bypass;
        tap->hasControl = true;
    }

    bool capturing = atomic_load_explicit(&MGCaptureSinkActive, memory_order_acquire);
    bool silentCapture = capturing && atomic_load_explicit(&MGCaptureMuteSpeakers, memory_order_acquire);

    if (capturing && !muted) {
        tap->pullTimeValid = false;
        MGResamplerReset(&tap->resampler);
        OSStatus err = tap->origProc(tap->origRefCon, ioActionFlags, inTimeStamp, inBusNumber, inNumberFrames, ioData);
        if (err != noErr) return err;
        bool isFloat = false, interleaved = false;
        if (inNumberFrames > 0 && inNumberFrames <= MG_TAP_SCRATCH_FRAMES &&
            MGAUTapLoadFormat(tap) && MGFormatSupported(&tap->format, &isFloat, &interleaved)) {
            int channels = (int)tap->format.mChannelsPerFrame;
            if (MGUnpackBufferList(ioData, channels, inNumberFrames, isFloat, interleaved, tap->scratch)) {
                MGDeliverCaptureFrames(tap->scratch, channels, tap->format.mSampleRate, inNumberFrames);
            }
        }
        if (silentCapture) {
            MGZeroBufferList(ioData);
            if (ioActionFlags) *ioActionFlags |= kAudioUnitRenderAction_OutputIsSilence;
        }
        return noErr;
    }

    if (muted) {
        OSStatus err = tap->origProc(tap->origRefCon, ioActionFlags, inTimeStamp, inBusNumber, inNumberFrames, ioData);
        MGZeroBufferList(ioData);
        if (ioActionFlags) *ioActionFlags |= kAudioUnitRenderAction_OutputIsSilence;
        tap->pullTimeValid = false;
        MGResamplerReset(&tap->resampler);
        return err;
    }

    if (bypass || MGDSPIsNeutral(settings)) {
        tap->pullTimeValid = false;
        MGResamplerReset(&tap->resampler);
        return tap->origProc(tap->origRefCon, ioActionFlags, inTimeStamp, inBusNumber, inNumberFrames, ioData);
    }

    bool isFloat = false, interleaved = false;
    if (inNumberFrames == 0 || inNumberFrames > MG_TAP_SCRATCH_FRAMES ||
        !MGAUTapLoadFormat(tap) || !MGFormatSupported(&tap->format, &isFloat, &interleaved)) {
        MGTapRenderDepth--;
        OSStatus passErr = tap->origProc(tap->origRefCon, ioActionFlags, inTimeStamp, inBusNumber, inNumberFrames, ioData);
        MGTapRenderDepth++;
        return passErr;
    }

    int channels = (int)tap->format.mChannelsPerFrame;
    double sampleRate = tap->format.mSampleRate;
    if (!tap->dsp.configured || tap->dsp.channels != channels ||
        fabs(tap->dsp.sampleRate - sampleRate) > 1.0 || !MGSettingsMatch(tap->dsp.settings, settings)) {
        MGDSPConfigure(&tap->dsp, sampleRate, channels, settings);
    }

    bool needResample = fabsf(settings.rate - 1.0f) >= 0.001f;
    if (!needResample) {
        tap->pullTimeValid = false;
        MGResamplerReset(&tap->resampler);
        OSStatus err = tap->origProc(tap->origRefCon, ioActionFlags, inTimeStamp, inBusNumber, inNumberFrames, ioData);
        if (err != noErr) return err;
        if (MGUnpackBufferList(ioData, channels, inNumberFrames, isFloat, interleaved, tap->scratch)) {
            MGDSPProcess(&tap->dsp, tap->scratch, inNumberFrames);
            MGPackBufferList(ioData, channels, inNumberFrames, isFloat, interleaved, tap->scratch);
        }
        return noErr;
    }

    if (!tap->pullTimeValid) {
        tap->pullSampleTime = inTimeStamp ? inTimeStamp->mSampleTime : 0.0;
        tap->pullTimeValid = true;
        MGResamplerReset(&tap->resampler);
    }
    tap->resampler.channels = channels;

    size_t needed = MGResamplerFramesNeeded(&tap->resampler, inNumberFrames, (double)settings.rate);
    int pulls = 0;
    while (needed > 0 && pulls < 3) {
        // Always pull full inNumberFrames blocks so host render callbacks never receive irregular sizes.
        size_t chunk = inNumberFrames;
        if (chunk > MG_TAP_SCRATCH_FRAMES) chunk = MG_TAP_SCRATCH_FRAMES;
        if (tap->resampler.count + chunk > tap->resampler.capacity) break;

        MGPullBufferList pullList;
        memset(&pullList, 0, sizeof(pullList));
        UInt32 sampleBytes = isFloat ? (UInt32)sizeof(float) : (UInt32)sizeof(int16_t);
        if (interleaved) {
            pullList.mNumberBuffers = 1;
            pullList.mBuffers[0].mNumberChannels = (UInt32)channels;
            pullList.mBuffers[0].mDataByteSize = (UInt32)(chunk * (size_t)channels * sampleBytes);
            pullList.mBuffers[0].mData = tap->pullRaw;
        } else {
            pullList.mNumberBuffers = (UInt32)channels;
            for (int c = 0; c < channels; c++) {
                pullList.mBuffers[c].mNumberChannels = 1;
                pullList.mBuffers[c].mDataByteSize = (UInt32)(chunk * sampleBytes);
                pullList.mBuffers[c].mData = isFloat ? (void *)tap->pullBuf[c] : (void *)(tap->pullRaw + (size_t)c * MG_TAP_SCRATCH_FRAMES * sizeof(int16_t));
            }
        }

        AudioTimeStamp ts;
        if (inTimeStamp) ts = *inTimeStamp;
        else memset(&ts, 0, sizeof(ts));
        ts.mSampleTime = tap->pullSampleTime;
        AudioUnitRenderActionFlags flags = 0;
        OSStatus err = tap->origProc(tap->origRefCon, &flags, &ts, inBusNumber, (UInt32)chunk, (AudioBufferList *)&pullList);
        if (err != noErr) {
            if (pulls == 0) return err;
            break;
        }
        // If a secondary pull returns silence (decoder buffer momentarily thin), stop rather than injecting silence.
        if (pulls > 0 && (flags & kAudioUnitRenderAction_OutputIsSilence)) {
            break;
        }
        tap->pullSampleTime += (double)chunk;
        if (!MGUnpackBufferList((const AudioBufferList *)&pullList, channels, chunk, isFloat, interleaved, tap->pullBuf)) {
            break;
        }
        size_t appended = MGResamplerAppend(&tap->resampler, tap->pullBuf, chunk);
        if (appended == 0) break;
        needed = MGResamplerFramesNeeded(&tap->resampler, inNumberFrames, (double)settings.rate);
        pulls++;
    }

    size_t produced = MGResamplerRead(&tap->resampler, tap->scratch, inNumberFrames, (double)settings.rate);
    if (produced < inNumberFrames) {
        // Gentle tail fade prevents clicks if the stream genuinely ran dry.
        size_t fade = produced < 32 ? produced : 32;
        for (int c = 0; c < channels; c++) {
            for (size_t f = 0; f < fade; f++) {
                float gain = (float)(fade - f) / (float)(fade + 1);
                tap->scratch[c][produced - fade + f] *= gain;
            }
            memset(tap->scratch[c] + produced, 0, (inNumberFrames - produced) * sizeof(float));
        }
    }
    MGDSPProcess(&tap->dsp, tap->scratch, inNumberFrames);
    MGPackBufferList(ioData, channels, inNumberFrames, isFloat, interleaved, tap->scratch);
    if (ioActionFlags) *ioActionFlags &= ~kAudioUnitRenderAction_OutputIsSilence;
    return noErr;
}

static OSStatus MGTapRender(void *inRefCon,
                            AudioUnitRenderActionFlags *ioActionFlags,
                            const AudioTimeStamp *inTimeStamp,
                            UInt32 inBusNumber,
                            UInt32 inNumberFrames,
                            AudioBufferList *ioData) {
    MGAUTap *tap = (MGAUTap *)inRefCon;
    if (!tap || !tap->origProc) return noErr;
    if (MGTapRenderDepth > 0) {
        return tap->origProc(tap->origRefCon, ioActionFlags, inTimeStamp, inBusNumber, inNumberFrames, ioData);
    }
    MGTapRenderDepth++;
    OSStatus err = MGTapRenderInner(tap, ioActionFlags, inTimeStamp, inBusNumber, inNumberFrames, ioData);
    MGTapRenderDepth--;
    return err;
}

static bool MGShouldTapAudioUnit(AudioUnit unit) {
    if (!unit) return false;
    AudioComponent comp = AudioComponentInstanceGetComponent(unit);
    if (!comp) return false;
    AudioComponentDescription desc;
    memset(&desc, 0, sizeof(desc));
    if (AudioComponentGetDescription(comp, &desc) != noErr) return false;
    return desc.componentType == kAudioUnitType_Output ||
           desc.componentType == kAudioUnitType_Mixer ||
           desc.componentType == kAudioUnitType_FormatConverter;
}

static OSStatus MGHookAudioUnitSetProperty(AudioUnit inUnit,
                                           AudioUnitPropertyID inID,
                                           AudioUnitScope inScope,
                                           AudioUnitElement inElement,
                                           const void *inData,
                                           UInt32 inDataSize) {
    if (!MGOrigAudioUnitSetProperty) return -1;
    if (inID == kAudioUnitProperty_StreamFormat && inScope == kAudioUnitScope_Input) {
        MGAUInvalidateFormat(inUnit, inElement);
        return MGOrigAudioUnitSetProperty(inUnit, inID, inScope, inElement, inData, inDataSize);
    }
    if (inID == kAudioUnitProperty_SetRenderCallback && inData && inDataSize >= sizeof(AURenderCallbackStruct) &&
        MGShouldTapAudioUnit(inUnit)) {
        const AURenderCallbackStruct *cb = (const AURenderCallbackStruct *)inData;
        if (cb->inputProc && cb->inputProc != MGTapRender) {
            MGAUTap *tap = MGAUTapCreate(inUnit, inElement, NULL, 0, cb->inputProc, cb->inputProcRefCon);
            if (tap) {
                MGAURegisterTap(tap);
                AURenderCallbackStruct wrapped = {MGTapRender, tap};
                return MGOrigAudioUnitSetProperty(inUnit, inID, inScope, inElement, &wrapped, sizeof(wrapped));
            }
        }
    }
    return MGOrigAudioUnitSetProperty(inUnit, inID, inScope, inElement, inData, inDataSize);
}

static OSStatus MGHookAudioOutputUnitStart(AudioUnit ci) {
    if (ci && MGShouldTapAudioUnit(ci) && !MGAUIsTapped(ci, 0) && MGOrigAudioUnitSetProperty) {
        AURenderCallbackStruct existing;
        memset(&existing, 0, sizeof(existing));
        UInt32 sz = sizeof(existing);
        if (AudioUnitGetProperty(ci, kAudioUnitProperty_SetRenderCallback, kAudioUnitScope_Input, 0, &existing, &sz) == noErr &&
            existing.inputProc && existing.inputProc != MGTapRender) {
            MGAUTap *tap = MGAUTapCreate(ci, 0, NULL, 0, existing.inputProc, existing.inputProcRefCon);
            if (tap) {
                MGAURegisterTap(tap);
                AURenderCallbackStruct wrapped = {MGTapRender, tap};
                MGOrigAudioUnitSetProperty(ci, kAudioUnitProperty_SetRenderCallback, kAudioUnitScope_Input, 0, &wrapped, sizeof(wrapped));
            }
        }
    }
    if (!MGOrigAudioOutputUnitStart) return -1;
    return MGOrigAudioOutputUnitStart(ci);
}

static OSStatus MGHookAUGraphSetNodeInputCallback(AUGraph inGraph,
                                                  AUNode inDestNode,
                                                  UInt32 inDestInputNumber,
                                                  const AURenderCallbackStruct *inInputCallback) {
    if (!MGOrigAUGraphSetNodeInputCallback) return -1;
    if (inInputCallback && inInputCallback->inputProc && inInputCallback->inputProc != MGTapRender) {
        AudioUnit unit = NULL;
        AUGraphNodeInfo(inGraph, inDestNode, NULL, &unit);
        MGAUTap *tap = MGAUTapCreate(unit, inDestInputNumber, inGraph, inDestNode,
                                     inInputCallback->inputProc, inInputCallback->inputProcRefCon);
        if (tap) {
            MGAURegisterTap(tap);
            AURenderCallbackStruct wrapped = {MGTapRender, tap};
            return MGOrigAUGraphSetNodeInputCallback(inGraph, inDestNode, inDestInputNumber, &wrapped);
        }
    }
    return MGOrigAUGraphSetNodeInputCallback(inGraph, inDestNode, inDestInputNumber, inInputCallback);
}

#pragma mark - AudioQueue Processing Tap

typedef struct MGAQTap {
    AudioQueueRef queue;
    AudioQueueProcessingTapRef tapRef;
    AudioStreamBasicDescription format;
    MGDSP dsp;
    float *scratchStorage;
    float *scratch[MG_DSP_MAX_CHANNELS];
    MGDSPSettings lastSettings;
    bool lastMuted;
    bool lastBypass;
    bool hasControl;
    float appliedRate;
    bool appliedTimePitchBypass;
    bool rateInitialized;
    struct MGAQTap *next;
} MGAQTap;

static pthread_mutex_t MGAQLock = PTHREAD_MUTEX_INITIALIZER;
static MGAQTap *MGAQList = NULL;

static OSStatus (*MGOrigAudioQueueNewOutput)(const AudioStreamBasicDescription *, AudioQueueOutputCallback, void *, CFRunLoopRef, CFStringRef, UInt32, AudioQueueRef *) = NULL;
static OSStatus (*MGOrigAudioQueueNewOutputWithDispatchQueue)(AudioQueueRef *, const AudioStreamBasicDescription *, UInt32, dispatch_queue_t, AudioQueueOutputCallbackBlock) = NULL;
static OSStatus (*MGOrigAudioQueueStart)(AudioQueueRef, const AudioTimeStamp *) = NULL;
static OSStatus (*MGOrigAudioQueueDispose)(AudioQueueRef, Boolean) = NULL;

static void MGAQTapCallback(void *inClientData,
                            AudioQueueProcessingTapRef inAQTap,
                            UInt32 inNumberFrames,
                            AudioTimeStamp *ioTimeStamp,
                            AudioQueueProcessingTapFlags *ioFlags,
                            UInt32 *outNumberFrames,
                            AudioBufferList *ioData) {
    MGAQTap *tap = (MGAQTap *)inClientData;
    OSStatus err = AudioQueueProcessingTapGetSourceAudio(inAQTap, inNumberFrames, ioTimeStamp, ioFlags, outNumberFrames, ioData);
    if (err != noErr || !tap || !outNumberFrames || *outNumberFrames == 0) return;

    atomic_store_explicit(&MGActiveBackend, 2, memory_order_relaxed);
    if (ioFlags && (*ioFlags & kAudioQueueProcessingTap_StartOfStream)) {
        MGDSPReset(&tap->dsp);
    }

    MGDSPSettings settings = tap->hasControl ? tap->lastSettings : (MGDSPSettings){1.0f, 0.0f, 0};
    bool muted = tap->hasControl ? tap->lastMuted : false;
    bool bypass = tap->hasControl ? tap->lastBypass : true;
    if (MGReadControl(&settings, &muted, &bypass)) {
        tap->lastSettings = settings;
        tap->lastMuted = muted;
        tap->lastBypass = bypass;
        tap->hasControl = true;
    }

    bool capturing = atomic_load_explicit(&MGCaptureSinkActive, memory_order_acquire);
    bool silentCapture = capturing && atomic_load_explicit(&MGCaptureMuteSpeakers, memory_order_acquire);

    UInt32 frames = *outNumberFrames;
    bool isFloat = false, interleaved = false;
    bool canProcess = frames <= MG_TAP_SCRATCH_FRAMES && MGFormatSupported(&tap->format, &isFloat, &interleaved);

    if (capturing && !muted) {
        if (canProcess) {
            int channels = (int)tap->format.mChannelsPerFrame;
            if (MGUnpackBufferList(ioData, channels, frames, isFloat, interleaved, tap->scratch)) {
                MGDeliverCaptureFrames(tap->scratch, channels, tap->format.mSampleRate, frames);
            }
        }
        if (silentCapture) MGZeroBufferList(ioData);
        return;
    }

    if (muted) {
        MGZeroBufferList(ioData);
        return;
    }
    if (bypass || MGDSPIsNeutral(settings) || !canProcess) return;

    int channels = (int)tap->format.mChannelsPerFrame;
    double sampleRate = tap->format.mSampleRate;
    if (!tap->dsp.configured || tap->dsp.channels != channels ||
        fabs(tap->dsp.sampleRate - sampleRate) > 1.0 || !MGSettingsMatch(tap->dsp.settings, settings)) {
        MGDSPConfigure(&tap->dsp, sampleRate, channels, settings);
    }
    if (MGUnpackBufferList(ioData, channels, frames, isFloat, interleaved, tap->scratch)) {
        MGDSPProcess(&tap->dsp, tap->scratch, frames);
        MGPackBufferList(ioData, channels, frames, isFloat, interleaved, tap->scratch);
    }
}

static void MGApplyRateToAudioQueueTap(MGAQTap *tap, MGDSPSettings settings, bool bypass) {
    if (!tap || !tap->queue) return;
    bool neutralRate = bypass || fabsf(settings.rate - 1.0f) < 0.001f;
    float rate = neutralRate ? 1.0f : settings.rate;
    bool tpBypass = neutralRate;
    if (tap->rateInitialized && tap->appliedTimePitchBypass == tpBypass &&
        fabsf(tap->appliedRate - rate) < 0.0005f) {
        return;
    }
    if (!tap->rateInitialized || tap->appliedTimePitchBypass != tpBypass) {
        UInt32 bypassProp = tpBypass ? 1 : 0;
        AudioQueueSetProperty(tap->queue, kAudioQueueProperty_TimePitchBypass, &bypassProp, sizeof(bypassProp));
        tap->appliedTimePitchBypass = tpBypass;
    }
    if (!tpBypass || !tap->rateInitialized || fabsf(tap->appliedRate - rate) >= 0.0005f) {
        AudioQueueSetParameter(tap->queue, kAudioQueueParam_PlayRate, rate);
        tap->appliedRate = rate;
    }
    tap->rateInitialized = true;
}

static void MGUpdateAllAudioQueues(MGDSPSettings settings, bool bypass) {
    pthread_mutex_lock(&MGAQLock);
    for (MGAQTap *cur = MGAQList; cur; cur = cur->next) {
        MGApplyRateToAudioQueueTap(cur, settings, bypass);
    }
    pthread_mutex_unlock(&MGAQLock);
}

static void MGAQAttachTapIfNeeded(AudioQueueRef q) {
    if (!q) return;
    pthread_mutex_lock(&MGAQLock);
    for (MGAQTap *cur = MGAQList; cur; cur = cur->next) {
        if (cur->queue == q) { pthread_mutex_unlock(&MGAQLock); return; }
    }
    pthread_mutex_unlock(&MGAQLock);

    // Enable Varispeed time-pitch (low latency, no FFT window glitches) and start bypassed at 1.0x.
    UInt32 enable = 1;
    AudioQueueSetProperty(q, kAudioQueueProperty_EnableTimePitch, &enable, sizeof(enable));
    UInt32 algo = kAudioQueueTimePitchAlgorithm_Varispeed;
    AudioQueueSetProperty(q, kAudioQueueProperty_TimePitchAlgorithm, &algo, sizeof(algo));
    UInt32 startBypass = 1;
    AudioQueueSetProperty(q, kAudioQueueProperty_TimePitchBypass, &startBypass, sizeof(startBypass));

    MGAQTap *tap = calloc(1, sizeof(MGAQTap));
    if (!tap) return;
    tap->scratchStorage = calloc((size_t)MG_DSP_MAX_CHANNELS * MG_TAP_SCRATCH_FRAMES, sizeof(float));
    if (!tap->scratchStorage) { free(tap); return; }
    for (int c = 0; c < MG_DSP_MAX_CHANNELS; c++) {
        tap->scratch[c] = tap->scratchStorage + (size_t)c * MG_TAP_SCRATCH_FRAMES;
    }
    tap->queue = q;
    tap->appliedRate = 1.0f;
    tap->appliedTimePitchBypass = true;
    tap->rateInitialized = true;
    UInt32 maxFrames = 0;
    AudioStreamBasicDescription procFmt;
    memset(&procFmt, 0, sizeof(procFmt));
    if (AudioQueueProcessingTapNew(q, MGAQTapCallback, tap, kAudioQueueProcessingTap_PreEffects,
                                   &maxFrames, &procFmt, &tap->tapRef) == noErr) {
        tap->format = procFmt;
        pthread_mutex_lock(&MGAQLock);
        tap->next = MGAQList;
        MGAQList = tap;
        pthread_mutex_unlock(&MGAQLock);
        MGDSPSettings settings = {1.0f, 0.0f, 0};
        bool muted = false, bypass = true;
        if (MGReadControl(&settings, &muted, &bypass)) {
            MGApplyRateToAudioQueueTap(tap, settings, bypass);
        }
    } else {
        free(tap->scratchStorage);
        free(tap);
    }
}

static OSStatus MGHookAudioQueueNewOutput(const AudioStreamBasicDescription *inFormat,
                                          AudioQueueOutputCallback inCallbackProc,
                                          void *inUserData,
                                          CFRunLoopRef inCallbackRunLoop,
                                          CFStringRef inCallbackRunLoopMode,
                                          UInt32 inFlags,
                                          AudioQueueRef *outAQ) {
    if (!MGOrigAudioQueueNewOutput) return -1;
    OSStatus err = MGOrigAudioQueueNewOutput(inFormat, inCallbackProc, inUserData, inCallbackRunLoop, inCallbackRunLoopMode, inFlags, outAQ);
    if (err == noErr && outAQ && *outAQ) MGAQAttachTapIfNeeded(*outAQ);
    return err;
}

static OSStatus MGHookAudioQueueNewOutputWithDispatchQueue(AudioQueueRef *outAQ,
                                                           const AudioStreamBasicDescription *inFormat,
                                                           UInt32 inFlags,
                                                           dispatch_queue_t inCallbackDispatchQueue,
                                                           AudioQueueOutputCallbackBlock inCallbackBlock) {
    if (!MGOrigAudioQueueNewOutputWithDispatchQueue) return -1;
    OSStatus err = MGOrigAudioQueueNewOutputWithDispatchQueue(outAQ, inFormat, inFlags, inCallbackDispatchQueue, inCallbackBlock);
    if (err == noErr && outAQ && *outAQ) MGAQAttachTapIfNeeded(*outAQ);
    return err;
}

static OSStatus MGHookAudioQueueStart(AudioQueueRef inAQ, const AudioTimeStamp *inStartTime) {
    if (inAQ) MGAQAttachTapIfNeeded(inAQ);
    if (!MGOrigAudioQueueStart) return -1;
    return MGOrigAudioQueueStart(inAQ, inStartTime);
}

static OSStatus MGHookAudioQueueDispose(AudioQueueRef inAQ, Boolean inImmediate) {
    if (inAQ) {
        pthread_mutex_lock(&MGAQLock);
        MGAQTap **cursor = &MGAQList;
        while (*cursor) {
            if ((*cursor)->queue == inAQ) {
                *cursor = (*cursor)->next;
                continue;
            }
            cursor = &(*cursor)->next;
        }
        pthread_mutex_unlock(&MGAQLock);
    }
    if (!MGOrigAudioQueueDispose) return -1;
    return MGOrigAudioQueueDispose(inAQ, inImmediate);
}

#pragma mark - AVAudioEngine Swizzle Path

static char MGPrivateEngineKey;
static char MGStreamChainKey;

@interface MGStreamEngineChain : NSObject
@property (nonatomic, strong) AVAudioUnitVarispeed *speed;
@property (nonatomic, strong) AVAudioUnitEQ *eq;
@property (nonatomic, strong) AVAudioUnitEffect *limiter;
@property (nonatomic) float savedVolume;
@property (nonatomic) BOOL volumeCaptured;
@property (nonatomic) BOOL applied;
@property (nonatomic) MGDSPSettings appliedSettings;
@property (nonatomic) bool appliedMuted;
@property (nonatomic) bool appliedBypass;
@end
@implementation MGStreamEngineChain
@end

static NSHashTable<AVAudioEngine *> *MGTrackedEngines = nil;
static pthread_mutex_t MGEngineLock = PTHREAD_MUTEX_INITIALIZER;

void MGStreamMarkPrivateEngine(AVAudioEngine *engine) {
    if (engine) objc_setAssociatedObject(engine, &MGPrivateEngineKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static void MGApplyToStreamEngine(AVAudioEngine *engine, MGDSPSettings settings, bool muted, bool bypass) {
    MGStreamEngineChain *chain = objc_getAssociatedObject(engine, &MGStreamChainKey);
    if (!chain) return;
    if (chain.applied && chain.appliedMuted == muted && chain.appliedBypass == bypass &&
        MGSettingsMatch(chain.appliedSettings, settings)) {
        return;
    }
    if (muted) {
        if (!chain.volumeCaptured) {
            chain.savedVolume = engine.mainMixerNode.outputVolume;
            chain.volumeCaptured = YES;
        }
        engine.mainMixerNode.outputVolume = 0.0f;
    } else if (chain.volumeCaptured) {
        engine.mainMixerNode.outputVolume = chain.savedVolume;
        chain.volumeCaptured = NO;
    }

    BOOL off = bypass || MGDSPIsNeutral(settings);
    chain.speed.rate = off ? 1.0f : settings.rate;
    chain.speed.bypass = off || fabsf(settings.rate - 1.0f) < 0.001f;

    double sampleRate = [engine.mainMixerNode outputFormatForBus:0].sampleRate;
    if (!(sampleRate > 1000.0)) sampleRate = 44100.0;
    for (int i = 0; i < MG_EQ_BANDS; i++) {
        AVAudioUnitEQFilterParameters *band = chain.eq.bands[(NSUInteger)i];
        float g = off ? 0.0f : MGEQPresetGain(settings.eq, i);
        band.gain = g;
        band.bypass = fabsf(g) < 0.01f || MGEQBandFrequency(i) >= (float)(0.45 * sampleRate);
    }
    float bFreq[3], bGain[3], bBW[3];
    MGDSPBassFilters(off ? 0.0f : settings.bass, bFreq, bGain, bBW);
    for (int i = 0; i < 3; i++) {
        AVAudioUnitEQFilterParameters *band = chain.eq.bands[(NSUInteger)(MG_EQ_BANDS + i)];
        band.frequency = bFreq[i];
        band.gain = bGain[i];
        band.bandwidth = bBW[i];
        band.bypass = fabsf(bGain[i]) < 0.01f;
    }
    chain.eq.globalGain = off ? 0.0f : MGDSPPreampDB(settings, sampleRate);
    BOOL eqOff = off || (settings.eq == 0 && settings.bass < 0.05f);
    chain.eq.bypass = eqOff;
    chain.limiter.bypass = eqOff;
    chain.appliedSettings = settings;
    chain.appliedMuted = muted;
    chain.appliedBypass = bypass;
    chain.applied = YES;
}

static void MGUpdateAllStreamEngines(MGDSPSettings settings, bool muted, bool bypass) {
    NSArray<AVAudioEngine *> *snapshot = nil;
    pthread_mutex_lock(&MGEngineLock);
    snapshot = MGTrackedEngines.allObjects;
    pthread_mutex_unlock(&MGEngineLock);
    for (AVAudioEngine *engine in snapshot) {
        @try {
            MGApplyToStreamEngine(engine, settings, muted, bypass);
        } @catch (NSException *ignored) {
            (void)ignored;
        }
    }
}

static MGStreamEngineChain *MGEnsureEngineChain(AVAudioEngine *engine) {
    MGStreamEngineChain *chain = objc_getAssociatedObject(engine, &MGStreamChainKey);
    if (chain) return chain;
    chain = [MGStreamEngineChain new];
    chain.speed = [AVAudioUnitVarispeed new];
    chain.eq = [[AVAudioUnitEQ alloc] initWithNumberOfBands:MG_DSP_FILTERS];
    for (int i = 0; i < MG_EQ_BANDS; i++) {
        AVAudioUnitEQFilterParameters *band = chain.eq.bands[(NSUInteger)i];
        band.filterType = AVAudioUnitEQFilterTypeParametric;
        band.frequency = MGEQBandFrequency(i);
        band.bandwidth = 1.0f;
    }
    chain.eq.bands[MG_EQ_BANDS].filterType = AVAudioUnitEQFilterTypeLowShelf;
    chain.eq.bands[MG_EQ_BANDS + 1].filterType = AVAudioUnitEQFilterTypeParametric;
    chain.eq.bands[MG_EQ_BANDS + 2].filterType = AVAudioUnitEQFilterTypeParametric;
    AudioComponentDescription limDesc = {kAudioUnitType_Effect, kAudioUnitSubType_PeakLimiter, kAudioUnitManufacturer_Apple, 0, 0};
    chain.limiter = [[AVAudioUnitEffect alloc] initWithAudioComponentDescription:limDesc];
    AudioUnitSetParameter(chain.limiter.audioUnit, kLimiterParam_AttackTime, kAudioUnitScope_Global, 0, 0.002f, 0);
    AudioUnitSetParameter(chain.limiter.audioUnit, kLimiterParam_DecayTime, kAudioUnitScope_Global, 0, 0.060f, 0);
    AudioUnitSetParameter(chain.limiter.audioUnit, kLimiterParam_PreGain, kAudioUnitScope_Global, 0, 0.0f, 0);
    [engine attachNode:chain.speed];
    [engine attachNode:chain.eq];
    [engine attachNode:chain.limiter];
    objc_setAssociatedObject(engine, &MGStreamChainKey, chain, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    pthread_mutex_lock(&MGEngineLock);
    if (!MGTrackedEngines) MGTrackedEngines = [NSHashTable weakObjectsHashTable];
    [MGTrackedEngines addObject:engine];
    pthread_mutex_unlock(&MGEngineLock);
    return chain;
}

static void (*MGOrigEngineConnect3)(id, SEL, AVAudioNode *, AVAudioNode *, AVAudioFormat *) = NULL;
static void (*MGOrigEngineConnect5)(id, SEL, AVAudioNode *, AVAudioNode *, AVAudioNodeBus, AVAudioNodeBus, AVAudioFormat *) = NULL;

static BOOL MGIsInternalChainNode(AVAudioEngine *engine, AVAudioNode *node) {
    MGStreamEngineChain *chain = objc_getAssociatedObject(engine, &MGStreamChainKey);
    if (!chain) return NO;
    return node == chain.speed || node == chain.eq || node == chain.limiter;
}

static void MGSwizzledConnect3(AVAudioEngine *self, SEL _cmd, AVAudioNode *node1, AVAudioNode *node2, AVAudioFormat *format) {
    if (!MGOrigEngineConnect3) return;
    BOOL intercept = !objc_getAssociatedObject(self, &MGPrivateEngineKey) &&
                     node1 && node2 &&
                     (node2 == self.mainMixerNode || node2 == self.outputNode) &&
                     !MGIsInternalChainNode(self, node1) &&
                     !MGIsInternalChainNode(self, node2);
    if (intercept) {
        @try {
            MGStreamEngineChain *chain = MGEnsureEngineChain(self);
            MGOrigEngineConnect3(self, _cmd, node1, chain.speed, format);
            MGOrigEngineConnect3(self, _cmd, chain.speed, chain.eq, format);
            MGOrigEngineConnect3(self, _cmd, chain.eq, chain.limiter, format);
            MGOrigEngineConnect3(self, _cmd, chain.limiter, node2, format);
            atomic_store_explicit(&MGActiveBackend, 3, memory_order_relaxed);
            MGDSPSettings settings = {1.0f, 0.0f, 0};
            bool muted = false, bypass = true;
            MGReadControl(&settings, &muted, &bypass);
            MGApplyToStreamEngine(self, settings, muted, bypass);
            return;
        } @catch (NSException *ignored) {
            (void)ignored;
        }
    }
    MGOrigEngineConnect3(self, _cmd, node1, node2, format);
}

static void MGSwizzledConnect5(AVAudioEngine *self, SEL _cmd, AVAudioNode *node1, AVAudioNode *node2, AVAudioNodeBus bus1, AVAudioNodeBus bus2, AVAudioFormat *format) {
    if (!MGOrigEngineConnect5) return;
    BOOL intercept = !objc_getAssociatedObject(self, &MGPrivateEngineKey) &&
                     node1 && node2 &&
                     (node2 == self.mainMixerNode || node2 == self.outputNode) &&
                     !MGIsInternalChainNode(self, node1) &&
                     !MGIsInternalChainNode(self, node2);
    if (intercept) {
        @try {
            MGStreamEngineChain *chain = MGEnsureEngineChain(self);
            MGOrigEngineConnect5(self, _cmd, node1, chain.speed, bus1, 0, format);
            MGOrigEngineConnect5(self, _cmd, chain.speed, chain.eq, 0, 0, format);
            MGOrigEngineConnect5(self, _cmd, chain.eq, chain.limiter, 0, 0, format);
            MGOrigEngineConnect5(self, _cmd, chain.limiter, node2, 0, bus2, format);
            atomic_store_explicit(&MGActiveBackend, 3, memory_order_relaxed);
            MGDSPSettings settings = {1.0f, 0.0f, 0};
            bool muted = false, bypass = true;
            MGReadControl(&settings, &muted, &bypass);
            MGApplyToStreamEngine(self, settings, muted, bypass);
            return;
        } @catch (NSException *ignored) {
            (void)ignored;
        }
    }
    MGOrigEngineConnect5(self, _cmd, node1, node2, bus1, bus2, format);
}

static void MGInstallEngineSwizzle(void) {
    Class cls = AVAudioEngine.class;
    Method m3 = class_getInstanceMethod(cls, @selector(connect:to:format:));
    if (m3) MGOrigEngineConnect3 = (void (*)(id, SEL, AVAudioNode *, AVAudioNode *, AVAudioFormat *))method_setImplementation(m3, (IMP)MGSwizzledConnect3);
    Method m5 = class_getInstanceMethod(cls, @selector(connect:to:fromBus:toBus:format:));
    if (m5) MGOrigEngineConnect5 = (void (*)(id, SEL, AVAudioNode *, AVAudioNode *, AVAudioNodeBus, AVAudioNodeBus, AVAudioFormat *))method_setImplementation(m5, (IMP)MGSwizzledConnect5);
}

#pragma mark - MPRemoteCommand Pause Interception

typedef MPRemoteCommandHandlerStatus (^MGRemoteHandlerBlock)(MPRemoteCommandEvent *);

@interface MGPauseTargetRecord : NSObject
@property (nonatomic, weak) id target;
@property (nonatomic) SEL action;
@property (nonatomic, copy) MGRemoteHandlerBlock handler;
@end
@implementation MGPauseTargetRecord
@end

static NSMutableArray<MGPauseTargetRecord *> *MGPauseTargets = nil;
static void (*MGOrigAddTargetAction)(id, SEL, id, SEL) = NULL;
static id (*MGOrigAddTargetHandler)(id, SEL, MGRemoteHandlerBlock) = NULL;

static void MGRecordRemoteTarget(MPRemoteCommand *cmd, id target, SEL action, MGRemoteHandlerBlock handler) {
    MPRemoteCommandCenter *center = MPRemoteCommandCenter.sharedCommandCenter;
    if (cmd != center.pauseCommand) return;
    if (!MGPauseTargets) MGPauseTargets = [NSMutableArray array];
    MGPauseTargetRecord *rec = [MGPauseTargetRecord new];
    rec.target = target;
    rec.action = action;
    rec.handler = handler;
    [MGPauseTargets addObject:rec];
}

static void MGSwizzledAddTargetAction(MPRemoteCommand *self, SEL _cmd, id target, SEL action) {
    if (target && action) MGRecordRemoteTarget(self, target, action, nil);
    if (MGOrigAddTargetAction) MGOrigAddTargetAction(self, _cmd, target, action);
}

static id MGSwizzledAddTargetHandler(MPRemoteCommand *self, SEL _cmd, MGRemoteHandlerBlock handler) {
    if (handler) MGRecordRemoteTarget(self, nil, NULL, handler);
    return MGOrigAddTargetHandler ? MGOrigAddTargetHandler(self, _cmd, handler) : nil;
}

static void MGInstallRemoteCommandSwizzle(void) {
    Class cls = MPRemoteCommand.class;
    Method m1 = class_getInstanceMethod(cls, @selector(addTarget:action:));
    if (m1) MGOrigAddTargetAction = (void (*)(id, SEL, id, SEL))method_setImplementation(m1, (IMP)MGSwizzledAddTargetAction);
    Method m2 = class_getInstanceMethod(cls, @selector(addTargetWithHandler:));
    if (m2) MGOrigAddTargetHandler = (id (*)(id, SEL, MGRemoteHandlerBlock))method_setImplementation(m2, (IMP)MGSwizzledAddTargetHandler);
}

static BOOL MGInvokeCapturedSpotifyPause(void) {
    BOOL invoked = NO;
    for (MGPauseTargetRecord *rec in [MGPauseTargets copy]) {
        @try {
            if (rec.handler) {
                rec.handler(nil);
                invoked = YES;
            } else if (rec.target && rec.action && [rec.target respondsToSelector:rec.action]) {
                ((void (*)(id, SEL, id))objc_msgSend)(rec.target, rec.action, nil);
                invoked = YES;
            }
        } @catch (NSException *ignored) {
            (void)ignored;
        }
    }
    return invoked;
}

#pragma mark - Structural Spotify Mini-Player Detection & UI Pause Fallback

static BOOL MGIsMangaGlassView(UIView *view) {
    for (UIView *cur = view; cur; cur = cur.superview) {
        if ([cur.accessibilityIdentifier hasPrefix:@"mg."]) return YES;
    }
    return NO;
}

static BOOL MGIsPauseControl(UIControl *control) {
    NSString *label = control.accessibilityLabel.lowercaseString ?: @"";
    NSString *ident = control.accessibilityIdentifier.lowercaseString ?: @"";
    if ([label isEqualToString:@"pause"]) return YES;
    if (([label containsString:@"pause"] || [ident containsString:@"pause"]) &&
        ![label containsString:@"play"] && ![ident containsString:@"autoplay"]) return YES;
    return NO;
}

static BOOL MGIsPlayOrPauseControl(UIControl *control) {
    if (MGIsPauseControl(control)) return YES;
    NSString *label = control.accessibilityLabel.lowercaseString ?: @"";
    NSString *ident = control.accessibilityIdentifier.lowercaseString ?: @"";
    if ([label isEqualToString:@"play"]) return YES;
    if ([ident containsString:@"playpause"] || [ident containsString:@"play_pause"]) return YES;
    return NO;
}

static UIView *MGFindSpotifyMiniPlayerView(UIWindow *window, CGFloat dockTop) {
    if (!window) return nil;
    CGSize size = window.bounds.size;
    if (size.width <= 0 || size.height <= 0) return nil;
    CGFloat maxBottom = dockTop > 0 ? dockTop + 22 : size.height;

    // Pass 1: class-name match
    NSMutableArray<UIView *> *queue = [window.subviews mutableCopy];
    UIView *best = nil;
    CGFloat bestMinY = CGFLOAT_MAX;
    for (NSUInteger i = 0; i < queue.count && i < 600; i++) {
        UIView *view = queue[i];
        if (view.hidden || view.alpha < 0.05 || MGIsMangaGlassView(view)) continue;
        NSString *name = NSStringFromClass(view.class).lowercaseString;
        BOOL matches = [name containsString:@"nowplayingbar"] || [name containsString:@"nowplaying_bar"] ||
                       [name containsString:@"miniplayer"] || [name containsString:@"nowplayingmini"] ||
                       [name containsString:@"playerbar"];
        if (matches) {
            CGRect rect = [view convertRect:view.bounds toView:window];
            if (rect.size.width > size.width * 0.65 && rect.size.height >= 40 && rect.size.height <= 104 &&
                CGRectGetMidY(rect) > size.height * 0.55 && CGRectGetMaxY(rect) <= maxBottom) {
                if (CGRectGetMinY(rect) < bestMinY) {
                    bestMinY = CGRectGetMinY(rect);
                    best = view;
                }
                continue;
            }
        }
        if (![view isKindOfClass:UIImageView.class] && queue.count < 600) {
            [queue addObjectsFromArray:view.subviews];
        }
    }
    if (best) return best;

    // Pass 2: structural search — locate a Play/Pause button in the lower bar region
    // and walk up to its full-width mini-player container.
    NSMutableArray<UIView *> *scan = [window.subviews mutableCopy];
    for (NSUInteger i = 0; i < scan.count && i < 800; i++) {
        UIView *view = scan[i];
        if (view.hidden || view.alpha < 0.05 || MGIsMangaGlassView(view)) continue;
        if ([view isKindOfClass:UIControl.class] && MGIsPlayOrPauseControl((UIControl *)view)) {
            CGRect btnRect = [view convertRect:view.bounds toView:window];
            if (CGRectGetMidY(btnRect) > size.height * 0.62 && CGRectGetMidY(btnRect) <= maxBottom &&
                btnRect.size.width >= 20 && btnRect.size.height >= 20) {
                for (UIView *anc = view.superview; anc && anc != window; anc = anc.superview) {
                    if (MGIsMangaGlassView(anc)) break;
                    CGRect r = [anc convertRect:anc.bounds toView:window];
                    if (r.size.width > size.width * 0.68 && r.size.height >= 44 && r.size.height <= 96 &&
                        CGRectGetMaxY(r) <= maxBottom && CGRectGetMinY(r) > size.height * 0.55) {
                        return anc;
                    }
                }
            }
        }
        if (![view isKindOfClass:UIImageView.class] && scan.count < 800) {
            [scan addObjectsFromArray:view.subviews];
        }
    }
    return nil;
}

UIView *MGSpotifyMiniPlayerView(UIWindow *window, CGFloat dockTop) {
    return MGFindSpotifyMiniPlayerView(window, dockTop);
}

CGRect MGSpotifyMiniPlayerFrame(UIWindow *window, CGFloat dockTop) {
    if (!window) return CGRectNull;
    UIView *bar = MGFindSpotifyMiniPlayerView(window, dockTop);
    if (bar) {
        CGRect rect = [bar convertRect:bar.bounds toView:window];
        if (!CGRectIsEmpty(rect)) return rect;
    }
    // Safety net: if Spotify has an active Now Playing track, reserve its mini-player
    // zone right above the dock so MangaGlass's local player can never cover it.
    NSDictionary *info = MPNowPlayingInfoCenter.defaultCenter.nowPlayingInfo;
    NSString *title = [info[MPMediaItemPropertyTitle] isKindOfClass:NSString.class] ? info[MPMediaItemPropertyTitle] : nil;
    if (title.length && dockTop > 80) {
        return CGRectMake(0, dockTop - 68, window.bounds.size.width, 64);
    }
    return CGRectNull;
}

static NSArray<UIWindow *> *MGAppWindows(void) {
    NSMutableArray<UIWindow *> *windows = [NSMutableArray array];
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class]) continue;
        for (UIWindow *window in ((UIWindowScene *)scene).windows) {
            if (window.windowLevel == UIWindowLevelNormal && !window.hidden) [windows addObject:window];
        }
    }
    return windows;
}

static UIControl *MGFindVisiblePauseControlInWindows(void) {
    for (UIWindow *window in MGAppWindows()) {
        NSMutableArray<UIView *> *queue = [window.subviews mutableCopy];
        for (NSUInteger i = 0; i < queue.count && i < 800; i++) {
            UIView *view = queue[i];
            if (view.hidden || view.alpha < 0.05 || MGIsMangaGlassView(view)) continue;
            if ([view isKindOfClass:UIControl.class]) {
                UIControl *control = (UIControl *)view;
                if (MGIsPauseControl(control) &&
                    (control.allControlEvents & (UIControlEventTouchUpInside | UIControlEventPrimaryActionTriggered))) {
                    return control;
                }
            }
            if (![view isKindOfClass:UIImageView.class] && queue.count < 800) {
                [queue addObjectsFromArray:view.subviews];
            }
        }
    }
    return nil;
}

void MGPauseSpotifyPlayback(void) {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ MGPauseSpotifyPlayback(); });
        return;
    }
    // 1. Trigger Spotify's own MPRemoteCommandCenter pauseCommand handler directly.
    MGInvokeCapturedSpotifyPause();
    // 2. Also tap any visible Spotify Pause UIControl as a belt-and-suspenders fallback.
    UIControl *pause = MGFindVisiblePauseControlInWindows();
    if (pause) {
        UIControlEvents events = pause.allControlEvents;
        if (events & UIControlEventTouchUpInside) [pause sendActionsForControlEvents:UIControlEventTouchUpInside];
        else if (events & UIControlEventPrimaryActionTriggered) [pause sendActionsForControlEvents:UIControlEventPrimaryActionTriggered];
    }
}

#pragma mark - Main-Thread Controller (Sync, Arbitration & Offline Auto-Fallback)

@interface MGStreamController : NSObject
+ (instancetype)shared;
- (void)start;
- (void)setPreviewTrack:(NSString *)track title:(NSString *)title artist:(NSString *)artist effects:(NSDictionary *)effects;
- (void)clearPreview;
- (NSString *)statusText;
@end

@implementation MGStreamController {
    NSTimer *_timer;
    NSTimeInterval _timerInterval;
    BOOL _started;
    BOOL _backgrounded;
    nw_path_monitor_t _network;
    BOOL _isOffline;
    BOOL _localPlaying;
    CFTimeInterval _localStartedAt;
    BOOL _lastSpotifyPlaying;
    CFTimeInterval _lastSpotifyPlayingAt;
    NSString *_lastSpotifyKey;
    NSString *_autoSwitchedKey;
    NSArray<NSDictionary *> *_cachedSongs;
    NSString *_previewTrack;
    NSString *_previewTitle;
    NSString *_previewArtist;
    NSDictionary *_previewEffects;
    BOOL _hasSynced;
    MGDSPSettings _lastSyncedSettings;
    bool _lastSyncedMuted;
    bool _lastSyncedBypass;
    CFTimeInterval _emptyInfoSince;
}

+ (instancetype)shared {
    static MGStreamController *instance;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ instance = [self new]; });
    return instance;
}

- (BOOL)needsBackgroundPolling {
    if (_localPlaying || _previewEffects) return YES;
    NSDictionary *saved = [NSUserDefaults.standardUserDefaults dictionaryForKey:@"com.custom.mangaglass.trackEffects"];
    return saved.count > 0;
}

- (void)updateTimerSchedule {
    NSTimeInterval desired = 0;
    NSTimeInterval tolerance = 0;
    if (!_backgrounded) {
        desired = 0.5;
        tolerance = 0.1;
    } else if ([self needsBackgroundPolling]) {
        desired = 2.5;
        tolerance = 0.75;
    }
    if (desired <= 0) {
        if (_timer) {
            [_timer invalidate];
            _timer = nil;
            _timerInterval = 0;
        }
        return;
    }
    if (_timer && fabs(_timerInterval - desired) < 0.01) return;
    [_timer invalidate];
    _timer = [NSTimer scheduledTimerWithTimeInterval:desired target:self selector:@selector(tick) userInfo:nil repeats:YES];
    _timer.tolerance = tolerance;
    _timerInterval = desired;
}

- (void)appDidEnterBackground:(NSNotification *)note {
    (void)note;
    _backgrounded = YES;
    [self updateTimerSchedule];
}

- (void)appWillEnterForeground:(NSNotification *)note {
    (void)note;
    _backgrounded = NO;
    [self updateTimerSchedule];
    [self tick];
}

- (void)start {
    if (_started) return;
    _started = YES;
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(localPlaybackChanged:) name:MGSongPlaybackChanged object:nil];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(effectsChanged:) name:MGTrackEffectsChanged object:nil];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(effectsChanged:) name:UIApplicationDidBecomeActiveNotification object:nil];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(appDidEnterBackground:) name:UIApplicationDidEnterBackgroundNotification object:nil];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(appWillEnterForeground:) name:UIApplicationWillEnterForegroundNotification object:nil];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(reloadLocalSongs:) name:MGCapturedSongSaved object:nil];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(reloadLocalSongs:) name:@"MGSongLibraryEdited" object:nil];
    [self reloadLocalSongs:nil];

    _network = nw_path_monitor_create();
    nw_path_monitor_set_queue(_network, dispatch_get_main_queue());
    __weak typeof(self) weakSelf = self;
    nw_path_monitor_set_update_handler(_network, ^(nw_path_t path) {
        typeof(self) owner = weakSelf;
        if (!owner) return;
        BOOL nowOffline = nw_path_get_status(path) != nw_path_status_satisfied;
        BOOL dropped = !owner->_isOffline && nowOffline;
        owner->_isOffline = nowOffline;
        if (!nowOffline) owner->_autoSwitchedKey = nil;
        if (dropped) [owner maybeSwitchToOffline];
    });
    nw_path_monitor_start(_network);

    _backgrounded = (UIApplication.sharedApplication.applicationState == UIApplicationStateBackground);
    [self updateTimerSchedule];
    [self tick];
}

- (void)reloadLocalSongs:(NSNotification *)note {
    (void)note;
    __weak typeof(self) weakSelf = self;
    [MGSongStore.shared list:^(NSArray<NSDictionary *> *songs, NSError *error) {
        typeof(self) owner = weakSelf;
        if (owner && !error && songs) {
            owner->_cachedSongs = songs;
            [owner syncEffects];
        }
    }];
}

- (void)localPlaybackChanged:(NSNotification *)note {
    (void)note;
    BOOL nowLocal = MGSongPlayer.shared.playing;
    if (nowLocal && !_localPlaying) {
        _localPlaying = YES;
        _localStartedAt = CACurrentMediaTime();
        MGPauseSpotifyPlayback();
    } else if (!nowLocal && _localPlaying) {
        _localPlaying = NO;
    }
    [self updateTimerSchedule];
    [self syncEffects];
}

- (void)effectsChanged:(NSNotification *)note {
    (void)note;
    [self updateTimerSchedule];
    [self syncEffects];
}

- (void)setPreviewTrack:(NSString *)track title:(NSString *)title artist:(NSString *)artist effects:(NSDictionary *)effects {
    _previewTrack = MGSpotifyTrackKey(track);
    _previewTitle = [title copy];
    _previewArtist = [artist copy];
    _previewEffects = [effects copy];
    [self updateTimerSchedule];
    [self syncEffects];
}

- (void)clearPreview {
    _previewTrack = nil;
    _previewTitle = nil;
    _previewArtist = nil;
    _previewEffects = nil;
    [self updateTimerSchedule];
    [self syncEffects];
}

- (BOOL)previewMatchesTrack:(NSString *)track title:(NSString *)title artist:(NSString *)artist {
    if (!_previewEffects) return NO;
    if (_previewTrack.length && track.length && [_previewTrack isEqualToString:track]) return YES;
    if (_previewTitle.length && title.length &&
        [_previewTitle caseInsensitiveCompare:title] == NSOrderedSame) {
        if (!_previewArtist.length || !artist.length) return YES;
        if ([_previewArtist caseInsensitiveCompare:artist] == NSOrderedSame) return YES;
        NSString * (^primary)(NSString *) = ^NSString *(NSString *s) {
            NSString *t = [s stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
            for (NSString *sep in @[@",", @" & ", @" · ", @" feat.", @" ft."]) {
                NSRange r = [t rangeOfString:sep options:NSCaseInsensitiveSearch];
                if (r.location != NSNotFound && r.location > 0) {
                    t = [[t substringToIndex:r.location] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
                }
            }
            return t;
        };
        NSString *a = primary(_previewArtist), *b = primary(artist);
        return a.length > 0 && b.length > 0 && [a caseInsensitiveCompare:b] == NSOrderedSame;
    }
    return NO;
}

- (void)maybeSwitchToOffline {
    if (!_isOffline || _localPlaying || !_cachedSongs.count) return;
    if (![[MGSettings shared] flag:@"offlineAutoFallback"]) return;

    NSDictionary *info = MPNowPlayingInfoCenter.defaultCenter.nowPlayingInfo;
    NSString *title = [info[MPMediaItemPropertyTitle] isKindOfClass:NSString.class] ? info[MPMediaItemPropertyTitle] : @"";
    NSString *artist = [info[MPMediaItemPropertyArtist] isKindOfClass:NSString.class] ? info[MPMediaItemPropertyArtist] : @"";
    NSString *external = [info[MPNowPlayingInfoPropertyExternalContentIdentifier] isKindOfClass:NSString.class] ? info[MPNowPlayingInfoPropertyExternalContentIdentifier] : nil;
    NSString *trackKey = MGSpotifyTrackKey(external);
    NSString *identity = trackKey ?: (title.length ? [NSString stringWithFormat:@"%@|%@", title, artist] : @"");
    if (!identity.length || [identity isEqualToString:_autoSwitchedKey]) return;

    double rate = [info[MPNowPlayingInfoPropertyPlaybackRate] doubleValue];
    BOOL recentPlay = (rate > 0.01) || (CACurrentMediaTime() - _lastSpotifyPlayingAt < 8.0);
    if (!recentPlay) return;

    NSDictionary *localSong = MGFindCapturedTrack(_cachedSongs, trackKey, title, artist);
    if (!localSong) return;

    NSUInteger index = [_cachedSongs indexOfObject:localSong];
    if (index == NSNotFound) index = 0;
    double elapsed = [info[MPNowPlayingInfoPropertyElapsedPlaybackTime] doubleValue];
    double duration = [info[MPMediaItemPropertyPlaybackDuration] doubleValue];
    NSTimeInterval resumeAt = (isfinite(elapsed) && elapsed > 0.5 && (!isfinite(duration) || duration <= 0 || elapsed < duration - 2.0)) ? elapsed : 0;

    _autoSwitchedKey = identity;
    MGPauseSpotifyPlayback();
    [MGSongPlayer.shared playSongs:_cachedSongs startingAt:index shuffled:NO seekTo:resumeAt error:NULL];
}

- (void)tick {
    NSDictionary *info = MPNowPlayingInfoCenter.defaultCenter.nowPlayingInfo;
    NSString *title = [info[MPMediaItemPropertyTitle] isKindOfClass:NSString.class] ? info[MPMediaItemPropertyTitle] : @"";
    NSString *artist = [info[MPMediaItemPropertyArtist] isKindOfClass:NSString.class] ? info[MPMediaItemPropertyArtist] : @"";
    NSString *external = [info[MPNowPlayingInfoPropertyExternalContentIdentifier] isKindOfClass:NSString.class] ? info[MPNowPlayingInfoPropertyExternalContentIdentifier] : nil;
    NSString *trackKey = MGSpotifyTrackKey(external);
    NSString *identity = trackKey ?: (title.length ? [NSString stringWithFormat:@"%@|%@", title, artist] : @"");

    double rate = [info[MPNowPlayingInfoPropertyPlaybackRate] doubleValue];
    BOOL spotifyPlaying = (rate > 0.01);
    if (!spotifyPlaying && _localPlaying) {
        spotifyPlaying = (MGFindVisiblePauseControlInWindows() != nil);
    }
    if (spotifyPlaying) _lastSpotifyPlayingAt = CACurrentMediaTime();

    if (_localPlaying) {
        CFTimeInterval elapsed = CACurrentMediaTime() - _localStartedAt;
        if (elapsed > 1.2 && spotifyPlaying) {
            BOOL resumed = !_lastSpotifyPlaying;
            BOOL trackChanged = identity.length && _lastSpotifyKey.length && ![identity isEqualToString:_lastSpotifyKey];
            if (resumed || trackChanged) {
                [MGSongPlayer.shared stop];
                _localPlaying = NO;
            }
        }
    } else if (_isOffline) {
        if (identity.length && _lastSpotifyKey.length && ![identity isEqualToString:_lastSpotifyKey]) {
            _autoSwitchedKey = nil;
        }
        [self maybeSwitchToOffline];
    }

    _lastSpotifyPlaying = spotifyPlaying;
    if (identity.length) _lastSpotifyKey = identity;
    [self syncEffects];
}

- (void)syncEffects {
    NSDictionary *info = MPNowPlayingInfoCenter.defaultCenter.nowPlayingInfo;
    NSString *title = [info[MPMediaItemPropertyTitle] isKindOfClass:NSString.class] ? info[MPMediaItemPropertyTitle] : @"";
    NSString *artist = [info[MPMediaItemPropertyArtist] isKindOfClass:NSString.class] ? info[MPMediaItemPropertyArtist] : @"";
    NSString *external = [info[MPNowPlayingInfoPropertyExternalContentIdentifier] isKindOfClass:NSString.class] ? info[MPNowPlayingInfoPropertyExternalContentIdentifier] : nil;
    NSString *trackKey = MGSpotifyTrackKey(external);

    bool muted = _localPlaying ? true : false;
    bool recording = MGOfflineCapture.shared.enabled ? true : false;

    // Debounce transient empty nowPlayingInfo flickers near track boundaries so effects never toggle off/on mid-song.
    if (!recording && !trackKey.length && !title.length && !_previewEffects) {
        CFTimeInterval now = CACurrentMediaTime();
        if (_emptyInfoSince <= 0) _emptyInfoSince = now;
        if (_hasSynced && (now - _emptyInfoSince) < 2.0) {
            if (_lastSyncedMuted != muted) {
                _lastSyncedMuted = muted;
                MGWriteControl(_lastSyncedSettings, muted, _lastSyncedBypass);
                MGUpdateAllStreamEngines(_lastSyncedSettings, muted, _lastSyncedBypass);
            }
            return;
        }
    } else {
        _emptyInfoSince = 0;
    }

    NSDictionary *active = nil;
    if (!recording) {
        if ([self previewMatchesTrack:trackKey title:title artist:artist]) {
            active = _previewEffects;
        } else if (trackKey.length || title.length) {
            active = MGTrackEffectsFor(trackKey, title, artist);
        }
    }

    MGDSPSettings settings = {1.0f, 0.0f, 0};
    if (active) {
        settings.rate = [active[@"rate"] floatValue] ?: 1.0f;
        settings.bass = [active[@"bass"] floatValue];
        settings.eq = (int)[active[@"eq"] integerValue];
    }
    settings = MGDSPNormalize(settings);
    bool bypass = recording || MGDSPIsNeutral(settings);

    if (_hasSynced && _lastSyncedMuted == muted && _lastSyncedBypass == bypass &&
        MGSettingsMatch(_lastSyncedSettings, settings)) {
        return;
    }
    _hasSynced = YES;
    _lastSyncedSettings = settings;
    _lastSyncedMuted = muted;
    _lastSyncedBypass = bypass;

    MGWriteControl(settings, muted, bypass);
    MGUpdateAllAudioQueues(settings, bypass);
    MGUpdateAllStreamEngines(settings, muted, bypass);
}

- (NSString *)statusText {
    if (MGOfflineCapture.shared.enabled) return @"Live effects paused while recording clean copy";
    int backend = atomic_load_explicit(&MGActiveBackend, memory_order_relaxed);
    const char *path = backend == 1 ? "AudioUnit" : backend == 2 ? "AudioQueue" : backend == 3 ? "AVAudioEngine" : NULL;
    if (path) return [NSString stringWithFormat:@"Live Spotify audio active (%s)", path];
    size_t hooks = MGRebindMatchedCount();
    return [NSString stringWithFormat:@"Live Spotify audio ready · play a song in Spotify (%zu hooks)", hooks];
}

@end

void MGStreamEffectsStart(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        MGRebinding bindings[] = {
            {"AudioUnitSetProperty", (void *)MGHookAudioUnitSetProperty, (void **)&MGOrigAudioUnitSetProperty},
            {"AudioOutputUnitStart", (void *)MGHookAudioOutputUnitStart, (void **)&MGOrigAudioOutputUnitStart},
            {"AUGraphSetNodeInputCallback", (void *)MGHookAUGraphSetNodeInputCallback, (void **)&MGOrigAUGraphSetNodeInputCallback},
            {"AudioQueueNewOutput", (void *)MGHookAudioQueueNewOutput, (void **)&MGOrigAudioQueueNewOutput},
            {"AudioQueueNewOutputWithDispatchQueue", (void *)MGHookAudioQueueNewOutputWithDispatchQueue, (void **)&MGOrigAudioQueueNewOutputWithDispatchQueue},
            {"AudioQueueStart", (void *)MGHookAudioQueueStart, (void **)&MGOrigAudioQueueStart},
            {"AudioQueueDispose", (void *)MGHookAudioQueueDispose, (void **)&MGOrigAudioQueueDispose},
        };
        MGRebindSymbols(bindings, sizeof(bindings) / sizeof(bindings[0]));
        MGInstallEngineSwizzle();
        MGInstallRemoteCommandSwizzle();
        dispatch_async(dispatch_get_main_queue(), ^{
            [MGStreamController.shared start];
        });
    });
}

void MGStreamPreview(NSString *track, NSString *title, NSString *artist, NSDictionary *effects) {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ MGStreamPreview(track, title, artist, effects); });
        return;
    }
    [MGStreamController.shared setPreviewTrack:track title:title artist:artist effects:effects];
}

void MGStreamEndPreview(void) {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ MGStreamEndPreview(); });
        return;
    }
    [MGStreamController.shared clearPreview];
}

NSString *MGStreamEffectsStatus(void) {
    return [MGStreamController.shared statusText];
}

#pragma clang diagnostic pop
