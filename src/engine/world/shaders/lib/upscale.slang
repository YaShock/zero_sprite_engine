// E5 (2026-12-23): the upscaler: the scene drawn smaller than the frame, its camera moved by a part of a pixel
// each frame, built up over the frames into the whole picture. After AMD's FidelityFX Super Resolution 3.1 (its
// kernels, weights and history clamp; FidelityFX SDK 1.1.4, licence below), without its guesses where NME knows:
// which shape each pixel shows, how it moved and what lights it (upscale_prepare); the eye's picture goes in, so
// no exposure or tone mapping either. Three passes (theirs has eight): upscale_prepare, upscale_blend, upscale_sharpen.
//
// Copyright (C) 2024 Advanced Micro Devices, Inc.
//
// Permission is hereby granted, free of charge, to any person obtaining a copy of this software and associated
// documentation files (the "Software"), to deal in the Software without restriction, including without limitation
// the rights to use, copy, modify, merge, publish, distribute, sublicense, and/or sell copies of the Software, and
// to permit persons to whom the Software is furnished to do so, subject to the following conditions:
//
// The above copyright notice and this permission notice shall be included in all copies or substantial portions of
// the Software.
//
// THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO
// THE WARRANTIES OF MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
// AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF
// CONTRACT, TORT OR OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS
// IN THE SOFTWARE.

// What a pixel shows, in 8 bytes, written by scene_shade (which has it all at hand; p.counts.z & 256 or 512: into
// which of the two), read by upscale_prepare as this frame's and once more as the last one's:
// x: its shape (NONE: sky), y: its distance (half float) << 16 | in the sun's shadow << 15 | a spark over it << 14
// | one within 2 pixels << 13 | 8 bits of a hash of what lights it
#include "halves.slang"
static const uint NOTE_DARK = 0x8000u, NOTE_SPARK = 0x4000u, NOTE_BY_SPARK = 0x2000u;
uint2 note_of(uint4 v, uint lights) { // vis's four, the lamps' and fires' bits
    if (v.y == 0xffffffffu) return uint2(v.y, 0x7c00u << 16);
    bool dark = (v.z >> 24) > 127u;
    return uint2(v.y >= 0xfffffffeu ? v.y : (v.y << 16) | ((v.z >> 8) & 0xffffu),
        (half_write(asfloat(v.x & 0x7fffffffu)) << 16) | (dark ? NOTE_DARK : 0u) | (((lights ^ (dark ? 0x80000000u : 0u)) * 0x9e3779b1u) >> 24)); // (any one light more or less gives another number)
}

struct Upscale { // world/upscale.odin's Upscale_Block
    float4 eye0;      // the last frame's camera (its true axes); eye0.w: the light's scale in the HDR image
    // right0.w: this frame's weight (1; less while nothing at all moves, for an even mean of all part pixels)
    float4 forward0;  // w: focal length
    float4 right0;
    float4 up0;       // w: from the glow in the air (fire_march) to the display's light (0: no glow near by)
    float4 eye;       // this frame's; w: the time, for the shooting stars (-1 by day)
    float4 forward;   // moved by its part of a pixel
    float4 right;
    float4 up;
    float4 sizes;     // the drawn picture's, the frame's
    float4 jitter;    // each frame's part of a pixel (drawn pixels): this one's, the last one's
    float4 flames;    // the part of the drawn picture with flames in it (pixels: x0, y0, x1, y1)
    uint4 flags;      // x: objects moved, y: the lights that fly (their bits), z: fires on (1), light averaged, not the display's values (2), such parts move (4), w: 1 start again (no history), 2 the scene's light changed
    // the fires (up to 32) as lights: the history of what they light follows their flicker (lit_by_fire)
    float4 fire_now[32];   // xyz: its place, w: its bit among the frame's lights (-1: none)
    float4 fire_before[32]; // the last frame's; w: its strength then over now
    float4 fire_look;      // x: a fire's own exposure over the scene's (eye_apply), yz: 1 / the fires' image's size
    float4 flying[6];      // with mist: the lights that fly (xyz, w: their reach; 0: none)
    float4 left;           // flags.z & 4: the part of the drawn picture where parts that `let_go` move (pixels: x0, y0, x1, y1)
};

// A display value where the light has grown by r (to the power FLICKER_SLOPE: r there): the display's curve taken as
// an S over the light's logarithm
static const float FLICKER_SLOPE = 0.5;
float3 relit(float3 v, float r) { return v * r / (1.0 - v + v * r); }
