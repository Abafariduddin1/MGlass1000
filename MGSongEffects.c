#include "MGSongEffects.h"
#include <math.h>

static const MGSongEffects presets[MGSongPresetCount] = {
    [MGOriginal] = {1, 0}, [MGSpedUp] = {1.25f, 0}, [MGSlowed] = {.8f, 0}, [MGBassBoosted] = {1, 6}
};
MGSongEffects MGNormalizeEffects(float rate, float bass) {
    rate = isfinite(rate) ? fmaxf(.5f, fminf(2, rate)) : 1;
    bass = isfinite(bass) ? fmaxf(0, fminf(12, bass)) : 0;
    return (MGSongEffects){roundf(rate * 100) / 100, roundf(bass * 2) / 2};
}
MGSongEffects MGEffectsForPreset(int preset) {
    return presets[preset >= 0 && preset < MGSongPresetCount ? preset : MGOriginal];
}
int MGMatchingPreset(MGSongEffects effects) {
    for (int i = 0; i < MGSongPresetCount; ++i)
        if (fabsf(effects.rate - presets[i].rate) < .001f && fabsf(effects.bass - presets[i].bass) < .01f) return i;
    return -1;
}
