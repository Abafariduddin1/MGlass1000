#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
test_dir="$(mktemp -d)"
trap 'rm -rf "$test_dir"' EXIT
cc -std=c11 -Wall -Wextra -Werror -pedantic MGReaderGeometry.c tests/reader_geometry_test.c -lm -o "$test_dir/reader_geometry_test"
"$test_dir/reader_geometry_test"
cc -std=c11 -Wall -Wextra -Werror -pedantic MGSongEffects.c tests/song_effects_test.c -lm -o "$test_dir/song_effects_test"
"$test_dir/song_effects_test"
cc -std=c11 -Wall -Wextra -Werror -pedantic MGCaptureRules.c tests/capture_rules_test.c -lm -o "$test_dir/capture_rules_test"
"$test_dir/capture_rules_test"
cc -std=c11 -Wall -Wextra -Werror -pedantic MGAudioDSP.c tests/audio_dsp_test.c -lm -o "$test_dir/audio_dsp_test"
"$test_dir/audio_dsp_test"
python3 tests/archive_test.py
if [[ "$(uname -s)" == 'Darwin' ]]; then
    cc -std=c11 -c MGCaptureRules.c -o "$test_dir/rules.o"
    cc -fobjc-arc -Wall -Wextra -Werror MGTrackRecording.m tests/track_recording_test.m "$test_dir/rules.o" -framework Foundation -framework AVFoundation -framework CoreMedia -framework AudioToolbox -o "$test_dir/track_recording_test"
    "$test_dir/track_recording_test" "$test_dir/capture.caf"
    python3 - "$test_dir/source.wav" <<'PYWAV'
import sys, wave
with wave.open(sys.argv[1], 'wb') as wav:
    wav.setparams((1, 2, 44100, 0, 'NONE', 'not compressed'))
    wav.writeframes(bytes(8820))
PYWAV
    cc -fobjc-arc -Wall -Wextra -Werror MGSongStore.m tests/song_store_test.m -framework Foundation -framework AVFoundation -o "$test_dir/song_store_test"
    "$test_dir/song_store_test" "$test_dir/songs" "$test_dir/source.wav"
    python3 tests/epub_fixtures.py "$test_dir/epubs"
    cc -std=c11 -Wall -Wextra -Werror -c MGArchive.c -o "$test_dir/archive.o"
    cc -fobjc-arc -Wall -Wextra -Werror MGEpubBook.m tests/epub_book_test.m "$test_dir/archive.o" -framework Foundation -lz -o "$test_dir/epub_book_test"
    "$test_dir/epub_book_test" "$test_dir/epubs"
fi
node --test worker/worker.test.mjs
