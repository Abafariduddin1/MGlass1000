#include "../MGSongEffects.h"
#include <assert.h>
#include <math.h>
#include <stdio.h>
int main(void) {
    for (int i = 0; i < MGSongPresetCount; ++i) {
        MGSongEffects preset = MGEffectsForPreset(i);
        assert(MGMatchingPreset(MGNormalizeEffects(preset.rate, preset.bass)) == i);
    }
    assert(MGMatchingPreset(MGEffectsForPreset(999)) == MGOriginal);
    assert(MGMatchingPreset(MGNormalizeEffects(NAN, INFINITY)) == MGOriginal);
    MGSongEffects extreme = MGNormalizeEffects(-1, 999);
    assert(extreme.rate == .5f && extreme.bass == 12);
    extreme = MGNormalizeEffects(999, -1);
    assert(extreme.rate == 2 && extreme.bass == 0);
    MGSongEffects custom = MGNormalizeEffects(1.374f, 4.3f);
    assert(fabsf(custom.rate - 1.37f) < .0001f && custom.bass == 4.5f);
    assert(MGMatchingPreset(custom) == -1);
    puts("Song presets, custom adjustments and persisted value limits passed.");
    return 0;
}
