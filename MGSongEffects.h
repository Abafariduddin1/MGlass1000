#pragma once
#include <stddef.h>

typedef struct { float rate, bass; } MGSongEffects;
enum { MGOriginal, MGSpedUp, MGSlowed, MGBassBoosted, MGSongPresetCount };

MGSongEffects MGNormalizeEffects(float rate, float bass);
MGSongEffects MGEffectsForPreset(int preset);
int MGMatchingPreset(MGSongEffects effects);
