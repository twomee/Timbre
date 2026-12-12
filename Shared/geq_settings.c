#include "geq_settings.h"

const geq_preset geq_presets[] = {
        /*                 32  64 125 250 500  1k  2k  4k  8k 16k */
        {"Flat", {0, 0, 0, 0, 0, 0, 0, 0, 0, 0}},
        {"Bass Boost", {6, 5, 4, 2, 0, 0, 0, 0, 0, 0}},
        {"Bass Reducer", {-6, -5, -4, -2, 0, 0, 0, 0, 0, 0}},
        {"Treble Boost", {0, 0, 0, 0, 0, 0, 2, 4, 5, 6}},
        {"Treble Reducer", {0, 0, 0, 0, 0, 0, -2, -4, -5, -6}},
        {"Vocal", {-2, -2, -1, 0, 2, 3, 3, 2, 0, -1}},
        {"Loudness", {6, 4, 0, 0, -2, 0, -1, -2, 4, 2}},
        {"V-Shape", {5, 4, 2, 0, -2, -2, 0, 2, 4, 5}},
        {"Acoustic", {4, 4, 3, 1, 2, 2, 3, 3, 3, 2}},
        {"Electronic", {4, 4, 1, 0, -2, 2, 1, 1, 4, 5}},
        {"Hip-Hop", {5, 4, 1, 3, -1, -1, 1, -1, 2, 3}},
        {"Rock", {5, 4, 3, 1, -1, -1, 1, 2, 3, 4}},
        {"Spoken Word", {-4, -3, 0, 1, 3, 4, 4, 3, 1, -3}},
};

const int geq_preset_count = (int)(sizeof(geq_presets) / sizeof(geq_presets[0]));
