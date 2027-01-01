# NME's light curve: the design case (2026-12-15)

> NME's design document, kept as written, with its measurements and history; paths are NME's ([`README.md`](README.md), "Now"). How the world renderer works now: section 6 of [`docs/ARCHITECTURE.md`](../../ARCHITECTURE.md).

What turns the scene's light (physical units) into the 8-bit frame, why each layer is the one
chosen, and why they fit together. The drawing: `light_curve_scheme.svg`. The to-do and the build
log: `README.md`, "To-do: back to the measured night curve".

## The rule

One owner per job. Each job has one published standard or measured model, and no layer redoes
another's job. A layer reads only what the layer before it hands over, in the units that standard
expects.

## The chain

| # | Job | Owner (standard) | Takes | Gives |
|---|---|---|---|---|
| 0 | Light's reach | Per-light radius, inverse-square, Karis window (UE, Unity HDRP, Frostbite) | lights | scene light |
| 1 | Units | Physical units, EV100 (Lagarde & de Rousiers 2014) | scene light | cd/m² |
| 3 | Exposure: where mid grey lands | The picture's meter (2026-12-15, the user: the hybrid, as Unreal, Unity HDRP, Godot): the frame's log-average luminance shown at 18% (Reinhard 2002's key; eye_meter.slang); NME_METER=ground: the old incident meter (18% card on open ground) | cd/m², the frame's log-average | scene-referred linear, mid grey 0.18 |
| 6 | Picture formation: the scene's range onto a display, the highlight shoulder, bright colours to white | Blender's AgX with contrast 1.25 and the white point 1.2 (the user, 2026-12-15: Blender's contrast-look step, saturation 1; the stops above mid grey x1.2, full white ~+4.4 stops; data/agx_c125_w1.2.bin, tools/bake_agx_look.py; NME_AGX_LOOK=c125: without the white point); NME_AGX_LOOK=base: AgX Base as Blender ships it (data/agx_base.bin; NME_EYE=agx, the Cycles check, uses it) | scene-referred linear, mid grey 0.18 | a display-referred picture, as for a day-adapted viewer |
| 5+7 | Night: brightness, contrast, colour at the scene's real light level | Wanat & Mantiuk 2014 retargeting, from the scene's level to the display's | the AgX picture at the scene's absolute brightness | the picture as seen at that level, on a 100 cd/m² display |
| 8 | Moon halo, moon grey, star gain (the moon's colour: ROLO, measured, since 2026-12-15) | Hand-set art values, tuned last | | |
| 9 | Encoding | sRGB (IEC 61966-2-1), triangular dither | display-relative linear | 8-bit frame |

Removed: the glare veil (layer 2), Krawczyk's key, the ACES curve, the custom fade to white
(AgX's own path to white replaces it), Wuerger's colour fading (W&M's colour step replaces it).

## Why these fit together

1. **AgX before W&M: allowed by W&M, not required.** W&M's input is either a display-referred
   picture with its source display's model, or a scene-referred image directly (their Fig. 2); their
   HDR night example (Fig. 13) uses the scene-referred one, beside a "best exposure" for comparison.
   (Corrected 2026-12-15: I had first written that the paper expects a picture first.) Fed raw HDR, as
   in the first build, W&M had no exposure anchor and no shoulder: bright skies set the scale.
2. **By day W&M steps aside, so the day picture is AgX's, as Cycles shows it.** Above ~100 cd/m²
   the eye's contrast sensitivity barely changes (W&M Fig. 7: 100 to 1,000 cd/m² hardly moves the
   curve), so retargeting a daylight picture to a 100 cd/m² display is close to identity. Cycles
   renders through the same AgX Base: with the same exposure, NME's day frames and the judge's are
   then comparable as pictures, not only as light.
3. **By night only W&M acts, with measured data.** As the scene's level falls, W&M lowers
   brightness and low contrast (Kulikowski's contrast matching, CSF thresholds), shifts hue
   (rods into the cone channels: Cao et al. 2008) and lowers saturation (s(Y) = Y / (Y + 0.108),
   W&M's matching experiment). No night key, no hand-set night grade.
4. **Each standard gets the units it was made for.** Exposure works on cd/m² and gives AgX
   scene-referred linear with mid grey 0.18, which is AgX's design centre (its log range runs
   about 12.5 stops under and 4 over 0.18). White balance is a scene-referred step before picture
   formation, as in film pipelines and, as I recall, Blender 4.3's white balance (to confirm). AgX
   gives Rec.709/sRGB display-referred values; W&M's colour step needs the display's primaries:
   the same Rec.709 primaries. The output display is the 100 cd/m² SDR reference (BT.1886),
   which is also what AgX's sRGB output assumes.
5. **No two layers compress the same range.** AgX compresses the scene's range once; W&M compresses
   only what night vision loses, and near-identity by day. Exposure is set once a scene; AgX and
   W&M have no exposure of their own.

## Known gaps (stated, not hidden)

- W&M's measurements stop at 0.1 cd/m² (saturation) and Cao's at 0.1 cd/m² (rods). Moonlit scenes
  span roughly 0.001-0.1 cd/m² (a white wall under a high full moon ~0.09, mid grey ~0.015; a
  quarter moon about ten times less; the full moon gives ~0.25-0.3 lux on the ground high up, 0.1
  lux at 30 deg, Smith et al. 1994): every moonlit scene lies at or below the data, so the night is
  extrapolated. (NME's test town, full moon 25 deg up: mid grey on open ground 0.006 cd/m².)
- W&M's input assumption: the AgX picture stands for how a day-adapted viewer sees the scene's
  relations. That is AgX's purpose, but not a measurement.
- AgX is a design (a picture-formation standard), not a model of the eye; it is chosen as the
  established look shared with the reference renderer.
- The stars (shown by their own point thresholds in E3i) still to bring back.
- White balance: the warm-light degree fix (Zhai & Luo 2018, to check) and its overlap with W&M's
  colour step by night (one owner to pick).
- W&M's local detail step: only fine detail, after the global step; add if detail looks flat.

## Build 1 (2026-12-15, debug/curve/7_agx_wm, compare_agx_wm.png)

- Day, dusk, blue hour: as intended (mid grey 21.7 cd/m², AgX's own 21.5: W&M near identity); the
  sunlit wall and the sky keep their tint.
- Night: too dark and grey. W&M's τ term keeps the picture as near the source's absolute luminance as
  it can, so a 0.03 cd/m² source sits on the display's black and tops out at 5.4 cd/m²; and AgX's
  shoulder has already put the windows and the fire at the source's white (0.03 cd/m²), so W&M sees
  them as dim and takes their colour (s(Y) at 0.03). The raw-HDR build kept their real brightness.
  Open: the night's brightness owner.

## Build 2 (2026-12-15, the user's option 1: debug/curve/8_night_step, compare_night_step.png)

The night step: W&M's curve for the scene's real light (Tn) and for the same scene at a photopic
200 cd/m² (Td: where Wuerger's sensitivities go flat and W&M's saturation reference), both over
AgX's window onto the real display; AgX's picture times 10^(Tn - Td) at each scene luminance (Td's
range squeeze cancels: AgX owns that), kept rising; saturation by s(Y)/s(Y at 200/la x Y), Y each
pixel's real luminance. Identity at or above 200 cd/m² (day, dusk exact).
- Mid grey shown: day 21.5, dusk 21.5, blue hour 19.4, moonlit 6.65, moonless 2.28 cd/m².
- The black moon fixed (inf in half floats times the white balance's negative terms: NaN).
- Lights at night white: the windows and the fire are 8-11 stops over the night's mid grey, past
  AgX's 4 over: its path to white, as a night photo. The fire-lit ground and walls grey: W&M's
  measured s(Y) at their real luminance. Open: whether both are right (the user).

## The Cycles check (2026-12-15, debug/cycles_check/cycles_check.png)

Same five views, 1280x720: NME with NME_EYE=agx (exposure + AgX only) against Cycles (1024 spp,
cobbled ground) through Blender's own AgX view at the same exposure (tools/cycles_agx.py).
- First finding: the "minimal AgX" fit (three.js/Godot) was 8-10 levels brighter than Blender's AgX
  (older AgX, decoded with 2.2 where Blender's is Rec.1886, 2.4). Replaced by Blender's own LUT,
  reproduced within half an 8-bit level of Blender's output. AgX's mid grey: 0.18 (was 0.215).
- Mean level NME / Cycles, mean |difference|: day 105.6 / 105.3, 1.3 (flat ground: town.json has no
  cobbles in NME); dusk 110.5 / 110.6, 5.3; blue hour 128.8 / 128.4, 6.2; moonlit 72.9 / 72.0, 8.4
  (NME's stars and Milky Way +4.8 in the upper half); bonfire 76.0 / 80.3, 9.0 (NME's ground -9:
  the light's 10 m reach, layer 0; Cycles' houses across the square warmer, lit by the fire).
- The windows and the fire's core are white in Cycles too: AgX at the night's exposure, not a bug.
- Not checkable against Cycles: the white balance and the night step (no eye in Cycles). The night
  step makes the night frames much greyer (moonlit 73 -> 42 mean, the fire's pool grey).

## The saturation data checked (2026-12-15)

W&M's s(Y) = Y / (Y + 0.108) is fitted to matches at 0.1-100 cd/m² (Fig. 11: an image's mean
luminance, against a 200 cd/m² reference); below 0.1 NME extrapolates it. An independent measured
set: Shin, Matsuki, Yaguchi & Shioiri 2004 (Optical Review 11(4) 272-278, Table 1): the cones'
red-green and yellow-blue gains, l(E) and m(E), fitted to haploscopic matches of Munsell chips at
1000 to 0.01 lx, each relative to 1000 lx. A mid-grey chip (N5, ~20%) at E lux is ~0.064 E cd/m²:

| mid grey (cd/m²) | 64 | 6.4 | 0.64 | 0.064 | 0.0064 | 0.00064 |
|---|---|---|---|---|---|---|
| Shin et al., mean of l and m | 1 | 0.72 | 0.36 | 0.16 | 0.046 | 0.019 |
| W&M s(Y) (extrapolated under 0.1) | 1.00 | 0.98 | 0.86 | 0.37 | 0.056 | 0.006 |

- At the moonlit level (the town's mid grey 0.006 cd/m²) the two agree: ~5% of daylight colour. The
  grey moonlit night is what both data sets say.
- In the middle (0.06-6 cd/m²) Shin et al. measure less colour than W&M (half or less at 0.64).
- Under ~0.001 cd/m² Shin et al. keep a little colour (0.02) and a rods' bluish signal (their b(E)
  0.06-0.1): colour seen even at 0.01 lx; W&M's extrapolation goes to zero. The rods' hue is layer
  7's other part (Cao et al. 2008), not built yet.
- Both are per adaptation level (a whole field at one light level); NME applies W&M's eq. 25 per
  pixel by its real luminance, as W&M do: a brighter patch keeps more colour.
- The bonfire is a small measured hearth (Medina-Alcaide et al. 2021: 38.6 lm, a torch's light):
  the ground it lights is ~0.02-0.2 cd/m², where both sets keep ~10-60% of the colour. A larger
  fire (thousands of lumens) would keep its orange.

## White balance fix (a), the light's colour (2026-12-15, debug/cycles_check/white_balance.png)

Zhai & Luo 2018 (Opt. Express 26(6)) could not be read (the publisher served no text). Their CIC 25
paper (2017, read) gives Deff = D0 (1 - e^(-T/T0)) for displays (D0 0.709, T0 814 K) and finds the
drop with colour temperature small for surface colours in a booth. Used instead: the same group's
immersive measurement, Smet, Zhai, Luo & Hanselaer 2017 (Opt. Express 25(7), Part II, coloured
illuminants), its model as published in their luxpy (smet2017_D), normalised to its peak and
multiplied with CIECAM02's D (light level). world.odin's light_colour_degree.
- Degrees: day 1.00, dusk 0.94 (colour 0.94), blue hour 0.73 (CIECAM02 0.83 x colour 0.88), moonlit
  0.80 (0.83 x 0.97). The scenes' open-ground light (the sun and the sky together) is only mildly
  coloured, so the change is small (dusk r-b +1, blue hour b +2 levels).
- Still against Cycles' unbalanced picture: dusk cooler (r-b -11 vs +4.5: the warm mix balanced
  away, the sky bluer), blue hour's purple largely greyed (r-b +8 vs +3, b 116 vs 132). Open (the
  user): whether that is the flattening to avoid.

## The screen viewer's adaptation floor removed (2026-12-15, the user)

The night step had judged the screen's viewer as adapted to at least 20% of the screen's white less
0.3 log (~10 cd/m²; E3i's, unverified; not W&M's). Now W&M's own rule: each pixel seen adapted to
its own luminance (La = L). Effect: under one level (mean blue hour 118.7 -> 118.6, moonlit
41.8 -> 41.0, bonfire 43.0 -> 42.2; the dark quarter unchanged). The scene side keeps a floor of its
own (the night eye adapted no lower than its level less 0.3 log, the same unverified 0.3).
Fixed reference assumptions left: the SDR reference display (100 cd/m², 1000:1). Nothing models
the player's own room or monitor (the user: an engine must not).

## White balance dropped (2026-12-15, the user)

The light's own colour is shown, as Cycles shows it (the code: shelved/white_balance). The day's
tones: debug/day_cycle/day_cycle.png (tools/day_cycle.py + day_cycle.ps1: town_dusk.json's street,
the sun +40 to -6 degrees). Mean rgb: +40 82 83 88 (neutral, cool sky); +6 114 109 109 and +3
125 115 115 (warm sunlit fronts); 0 to -4 ~131 117 122-128 (pink-mauve); -6 105 93 103 (mauve, the
windows' warm pools). The twilight comes out mauve rather than blue: from the sky model (the air's
twilight colour), not the curve; to check against measured twilight sky colours.

## The day against Godot (2026-12-15)

debug/day_cycle/day_cycle_godot.png (tools/day_cycle_godot.ps1; ../courtyard/godot/main.gd's new
--auto-exposure=on: CameraAttributesPractical, its defaults, scale 0.4). dusk_street, AgX in both, picture
mean: sun +40 / +20 / +10 / +6 / +3 / 0 / -2 / -4 / -6:
- NME (open-ground meter): 84 98 103 110 119 123 124 124 101
- Godot, NME's fixed exposure: 84 97 99 101 97 88 80 73 56
- Godot, its own auto exposure: 120 109 95 93 92 90 88 87 84
Same exposure, same picture down to +10 (above 200 cd/m²); below, NME is brighter (the night step,
which starts there: to check). Godot's metering of the picture flattens the day: noon the brightest,
the twilight held near the day's level.

## The hybrid exposure (2026-12-15, the user)

The picture's meter + the night step (layers 3 and 5+7). scene_shade's eye map (each 8 x 8 block's
log10 mean, cd/m²) averaged by eye_meter.slang into a host buffer a frame slot; world.odin's
meter_apply reads it two frames later and sets the exposure and the night step's curve. No easing
over time yet (the engines ease; the adaptation over time stays shelved). Stars, the moon's look and
the probes' night switch still keyed to open ground. Sheet: debug/day_cycle/day_cycle_hybrid.png.
Metered (cd/m²) vs open ground: +40 1970 / 4160, +10 507 / 744, 0 59.9 / 50.9, -4 4.42 / 3.81,
-6 0.374 / 0.394. Picture mean, sun +40 / +20 / +10 / +6 / +3 / 0 / -2 / -4 / -6:
- NME hybrid, AgX: 118 117 118 117 117 118 118 118 103
- Godot auto exposure, AgX: 120 109 95 93 92 90 88 87 84
- Godot auto exposure, Linear (its default tone): 126 115 103 102 103 102 99 96 90
NME holds the day's level down to -4 (the night step barely darkens above ~4 cd/m²: mid grey shown
17.2 at -2, 16.4 at -4) and its twilight is paler (the night step's saturation from 200 cd/m²).
Godot's plain average (scale 0.4) lets the bright twilight sky darken the street.

## Blender's AgX looks (2026-12-15)

NME_AGX_LOOK=punchy|mhc loads data/agx_<look>.bin: Blender's "AgX - Punchy" / "AgX - Medium High
Contrast" baked by tools/bake_agx_look.py (Blender's own OCIO: LookTransform in AgX Log, then the
sRGB display's AgX view, into NME's LUT domain). The method with no look gives back the base cube
(max 0.00004); between nodes vs OCIO on 4000 colours (trilinear): mean 0.26 / 0.36 levels, p99
3.1 / 4.2, max 12 / 17 (deep saturated shadows; the look's log space is not the LUT's). Punchy
darkens mid grey to 9.85 cd/m² (Blender: "a darkening punchy look"). Sheet:
debug/day_cycle/day_cycle_looks.png (exposure untouched: the picture meter).

Custom contrast (the user): bake_agx_look.py's contrast=<c> builds Blender's contrast looks' step
(log GradingPrimary, saturation 1, pivot -0.2, in AgX Log); contrast=1.2 gives back Medium High
Contrast exactly (diff 0). Baked: data/agx_c125.bin, agx_c130.bin (NME_AGX_LOOK=c125|c130). Sheet
debug/day_cycle/day_cycle_contrast.png; at noon mean / p2 / p98 / sat: 1.25 117/15/200/0.28, 1.3
118/13/202/0.28, Godot AgX (its 1.25) 120/20/196/0.26.

Default since 2026-12-15 (the user): contrast 1.25 (display.odin's AGX_LOOK_DEFAULT).

## The white-card check (2026-12-15)

A 90% white matte card, level in dusk_street's view (tools/day_cycle.py adds it; town_cycle_moon.json:
town_night with the windows dark). NME's light on level open ground (sky_build prints its lux and
rgb) against Spitschan et al. 2016 (Sci Rep 6:26756, Supplementary Table S2: the rural site, a
cosine collector, 30 June 2014; data in data/reference, tools/white_card_data.py), and the card's
pixel (tools/white_card.py, debug/white_card/white_card.png).

| sun | NME lux | measured lux | NME / measured | NME CCT | measured CCT |
|---|---|---|---|---|---|
| +10 | 12990 | 9406 | 1.38 | 4890 | 6620 |
| +6 | 6226 | 5701 | 1.09 | 4870 | 6850 |
| +3 | 2677 | 2437 | 1.10 | 5590 | 10960 |
| 0 | 887 | 1360 | 0.65 | 6850 | 9100 |
| -2 | 274 | 572 | 0.48 | 6950 | 9570 |
| -4 | 65.7 | 236 | 0.28 | 8970 | 12660 |
| -6 | 5.98 | 32.4 | 0.18 | 9020 | (x 0.219, y 0.229: deep blue) |

- Day light levels right (within 10% at +6, +3); twilight 2-5x too dark against this measurement
  (one evening, one site; the often-quoted end of civil twilight, ~3.4 lux, is lower than its 32).
- The colour is wrong from +10 down: NME's light is warm then mauve (too much red, too little green:
  rgb/luminance at -6 1.36 0.83 1.64 vs measured 0.37 1.05 2.40); the measured goes neutral, then
  blue (ozone's Chappuis absorption, the paper's explanation). The sky model's colour, not the curve.
- The full moon 25 deg up: 0.105 lux (Kyba et al. 2017: 0.05-0.1 typical, ~0.3 at most), 4910 K.
- On screen: noon card 226 223 220 (near white, not clipped); full moon a neutral grey 94; the card
  sits in a house's shadow at +10 to +3 (sky light only there).

## The spectral sky (2026-12-15, the user: "can we not compute a look up table once and for all?")

shared/shade/atmosphere.odin is spectral now: 48 bands of 10 nm, 360-830 nm (spectral.odin, from
tools/spectral_constants.py): the measured sun above the air (ASTM G-173, 133,000 lux; was white
128,000), Rayleigh as λ^-4, the haze's Ångström 1.3, ozone's own cross-section (the Chappuis band),
each band to linear sRGB through the CIE 1931 observer. sky_table.odin bakes it over the sun's
height (0.25° steps from -20° to +15°, 1° above: 216 maps) on every core in 8.4 s once a weather,
caches it (data/sky/sky_table_*.bin, 48 MB; SKY_TABLE_VERSION) and blends, rotates and adds the
moon's at runtime: 12 ms a change (was ~95 ms). The old RGB sky: shelved/sky_rgb_2026-12-15.

The white card again (debug/white_card/spectral; IES: the Lighting Handbook's clear-sky formula):

| sun | IES lux | NME lux | measured lux | NME CCT (was) | measured CCT |
|---|---|---|---|---|---|
| +40 | 72,370 | 74,830 | - | 5540 | - |
| +20 | 33,570 | 34,080 | - | 5260 | - |
| +10 | 14,110 | 13,010 | 9,406 | 5080 (4890) | 6620 |
| +6 | 7,893 | 6,137 | 5,701 | 5340 (4870) | 6850 |
| +3 | 4,623 | 2,634 | 2,437 | 6480 (5590) | 10960 |
| 0 | - | 882 | 1,360 | 8300 (6850) | 9100 |
| -2 | - | 267 | 572 | 9640 (6950) | 9570 |
| -4 | - | 63.3 | 236 | 13820 (8970) | 12660 |
| -6 | - | 5.62 | 32.4 | 16850 (9020) | deep blue |

- The twilight's colour fixed: 0° to -4° within the measured; -6° blue now (rgb/luminance 0.66
  1.02 1.80, was 1.36 0.83 1.64; measured 0.37 1.05 2.40), still less deep.
- Day levels match the IES formula at +20 and +40 (within 3%).
- Still open: the low sun a little warm (+10: 5080 vs 6620 K). Twilight brightness: see the band below.
- Picture means (the hybrid exposure): 117, 117, 118, 117, 116, 116, 116, 115, 100 from +40 to -6;
  the moon card 94 (the shot now waits 4 frames: the meter reads 2 frames late).

## The twilight band (2026-12-15, the user: "only one paper?")

tools/twilight_band.py (data/reference/twilight_band.csv, debug/white_card/twilight_band.png): clear-sky
light on level ground by the sun's height from Kishida 1985 (JARQ 22:247, Table 1, which also gives
Sharonov 1945 and Kimball 1916), Koomen et al. 1952 (JOSA 42:353, Sacramento Peak, 2800 m), USNO
Circular 171 (1987, the Navy's sun illuminance formula), Spitschan 2016, and IES for the day (lux):

| sun | NME | USNO | Kishida | Sharonov | Kimball | Koomen | Spitschan |
|---|---|---|---|---|---|---|---|
| 0 | 882 | 985 | 980 | 651 | - | 431 | 1360 |
| -2 | 267 | 169 | 330 | 203 | 162 | 93 | 572 |
| -4 | 63 | 24 | 52 | 31 | 33 | 14 | 236 |
| -6 | 5.6 | 3.0 | 5.2 | 3.0 | 4.3 | 1.3 | 32 |
| -8 | 1.07 | 0.34 | 0.52 | - | 0.43 | 0.46 | 3.7 |
| -12 | 0.022 | 0.0044 | - | - | - | - | 0.043 |

- Spitschan is the outlier: its curve lies on Kishida's if its sun is 1.6° lower (rms 0.13 in ln
  lux): likely a sun-height offset in its table, so its twilight colours compare 1.6° late too.
- NME's twilight was not too dark: it sat at the band's bright edge, 0° to -6°, and ran bright
  below it (-8°: 2x Kishida, 3x USNO; -12°: 5x USNO): the light fell too slowly in deep twilight.
- Fixed (2026-12-15, the user: "make those tables finer near the horizon"): the many-times
  scattering table had 32 sun angles (~4° a step near the horizon), smearing the earth's shadow;
  tools/sky_probe (lux by sun height, no GPU) tried each table finer: only that one mattered
  (transmittance 256x1024: <2%). Now 128 (256: within 3%), +0.3 s of bake, SKY_TABLE_VERSION 2.
  NME now (lux): 0° 845, -2° 264, -4° 46, -6° 5.1, -7° 1.55, -8° 0.47, -9° 0.15, -12° 0.0085:
  0.80-0.98x Kishida from 0° to -9°; -12° within 2x of USNO (0.0044; ~0.008 is often quoted).
- The day matches USNO and IES within 4-16% (+40 to +6).

## A lower white point (2026-12-15, the user: the noon card at 240; white=1.2 the default)

Exposure compensation (world.odin EXPOSURE_COMP_EV, NME_EV_COMP; default 0) needed +0.75-1 EV for
the card at 240 (AgX c1.25: +3 stops above grey 222, +4 stops 240): the whole picture 147-157.
Instead tools/bake_agx_look.py white=<k>: each E-Gamut channel's stops above mid grey times k
before AgX (its log range's top moved down, as Godot's agx_white); mid grey and shadows unchanged.
data/agx_c125_w1.33.bin (NME_AGX_LOOK=c125_w1.33): +3 stops 240, full white at ~+4 stops (was ~+5.3).
dusk_street, the middle house all albedo 1 (tools/day_cycle.py, house/fit/house2_white.json),
debug/white_card/w133 (day_loop.gif):

| sun | card (g) | white house front (g) | mean | pixels >= 250 |
|---|---|---|---|---|
| +40 | 236 | 236 | 121 | 0.8% |
| +20 | 225 | 244 | 122 | 4.2% |
| +10 | 182 (shade) | 227 | 127 | 6.0% |
| +6 | 186 (shade) | 204 | 126 | 3.4% |
| 0 | 197 | 191 | 125 | 0 |
| -6 | 177 | 194 | 108 | 0.3% |

The cost shows at low sun: sun-facing walls (+20: the white house's sunlit face; +10: the plaster of
every sun-facing wall, ~5x the ground's light while the meter reads the shaded street) clip flat.

white=1.2 (data/agx_c125_w1.2.bin, debug/white_card/w120): noon card 230 (1.33: 236, 1.0: 222);
pixels >= 250 / = 255: +20 4.1% / 0 (1.33: 4.2 / 1.3), +10 2.6 / 1.9 (6.0 / 2.5), +6 2.2 / 0.9
(3.4 / 1.4); means 119-124 by day.

## The moon's colour (2026-12-15, the user's order, item 4)

Was a hand-set tint (1.06 1.0 0.82 against the sun's light). Now ROLO, the USGS lunar disk reflectance
model (Kieffer & Stone 2005, AJ 129:2887: 32 bands, phase 1.55-97°, the lunar calibration standard),
with its Apollo-sample adjustment, coefficients as rimopy carries them (data/reference/rolo, LGPL-3.0),
in shared/shade/spectral.odin (tools/spectral_constants.py): atmosphere.odin's moon_tint(g) puts the
reflectance through the sun's spectrum and the CIE observer, per phase (the moon reddens as it wanes).
tools/moon_colour.py:

| phase g | ROLO lux above the air | Allen's | moonlight above the air | through the air at 25° | tint r g b |
|---|---|---|---|---|---|
| 7° (full) | 0.272 | 0.280 | 5010 K | 4075 K | 1.110 0.981 0.817 |
| 30° | 0.148 | 0.161 | 4870 K | 3990 K | 1.131 0.977 0.787 |
| 90° (quarter) | 0.028 | 0.030 | 4750 K | 3910 K | 1.150 0.973 0.760 |

- Applying the tint to the sun's rgb sky table is within 1% of the spectral product through the
  air: no second table.
- Brightness stays Allen's magnitude law (ROLO agrees within 3-8%), now as a share of the spectral
  sun (133,000 lux; it had used 128,000: the moon 4% brighter).
- The test town's full moon 25° up, open ground: 0.1075 lux (was 0.1035), 4665 K (was 4782 K; the
  direct moonlight ~4075 K, the moonlit sky adds a quarter of the light, bluer). The card on screen
  is neutral grey 100 (was 94): at 0.0026 cd/m² the night step takes all colour, as the eye does.

## The sky checks (2026-12-16, the user: "close the remaining gap", weather left out)

**Spitschan's rural sun heights were wrong.** Recomputed from its timestamps (EDT, NOAA's solar
position): the rural table (-s3.csv) holds the sun's heights at Philadelphia, not at Cherry Springs:
2.63° too low throughout (sd 0.05°); the city table (-s4.csv) is right (0.08°). tools/white_card_data.py
now recomputes the rural heights and loads the city evening too (light pollution below about -8°).
The earlier "1.6° offset" guess and "its twilight colours compare 1.6° late" are withdrawn. The rural
site also lost the low sun from +6° down (a forest park: skylight only, 10,000 K at +6°).

**The light on open ground, NME against all sources** (tools/twilight_band.py, tools/sky_colour_check.py;
NME from tools/sky_probe; Blender: tools/blender_sky_check.py, Cycles' Multiple Scattering sky on a
white plane, scaled to NME at +40°):

| sun | NME lux | median of the measured | NME CCT | Blender CCT | city CCT | rural CCT |
|---|---|---|---|---|---|---|
| +40 | 74,830 | 71,000-72,400 (USNO, IES) | 5540 | 5700 | - | - |
| +10 | 13,020 | 11,440 | 5080 | 5490 | 5510 | 6010 |
| +6 | 6,140 | 6,600 | 5340 | 5610 | 6010 | (no sun) |
| 0 | 845 | 600 | 8220 | 9620 | 12600 | 9330 |
| -2 | 264 | 170-190 | 9600 | 16240 | 13840 | 16520 |
| -4 | 46 | 24-31 | 12970 | (fails) | 18170 | 82990 |
| -6 | 5.1 | 2.6-3.0 | 15610 | (fails) | 31400 | 112400 |

Blender's sky is far too bright below -4° (24 lux at -6°): a reference down to about -2° only.
NME is warm from low sun on (+10: 400 K under Blender and the city) and in twilight, and 1.3-1.9x the
measured median from 0° to -6°.

**The sky by direction** (tools/sky_dir_check.py, debug/sky_check/sky_dir_*.png): NME's luminance
relative to the zenith against CIE S 011 / ISO 15469 clear sky type 12: within 10-25% across and away
from the sun at +40, +20, +10 and +3; round the sun 2-4x CIE's (its fit is smooth; NME's aerosol
peak, g 0.8, is sharp). The zenith 14,000 K by day.

**Not the numerics:** every step count 4x finer (view rays 128, rays to the sun 256, the scattered
light's table 256 directions x 64 steps) moves lux and CCT under 1% (tools/sky_probe trans_steps=,
ms_dirs=, ms_steps=, view_steps=). **Not the haze:** haze 0.5 or 2 moves CCT 100-300 K, either way.
**Ozone is the lever:** ozone x2 (600 DU, not physical) puts the twilight lux on the measured median
(-2: 165, -4: 27, -6: 2.9) and the day on Blender and the city (+10: 5650 K), twilight bluer (-2:
30,000 K, past them). The cross-sections are right (Bremen 2011: 5.0e-21 cm2 at 600 nm; 300 DU).
So something the model leaves out does in reality what more ozone does here. Candidates, not yet
tested: the O2 and water vapour bands (690, 720, 760, 820 nm: the reddest light on long paths), the
stratospheric aerosol layer (~20 km), the many-times scattering's approximation (Hillaire's,
isotropic) in twilight. A reference radiative-transfer code (libRadtran, spherical) would settle it.

## The viewer layer (2026-12-16, tried and shelved: shelved/viewer_layer)

The physical light stays as it is; src/world/viewer.odin shows its picture to an eye adapted to the
scene, on the fixed reference display (the display's own viewing condition is CIECAM02's convention:
the eye at 20% of its white, average surround; no player's room). Both parts CIECAM02 (CIE 159:2004),
within its photopic range (CIE 191: above 5 cd/m²); below it they hold their 5 cd/m² values and the
night step owns the night. NME_VIEWER=off turns it off. Snapshot before it:
snapshots/nme-2026-12-16-sky-checks.

- Brightness: the display luminance whose brightness Q (to the eye adapted to the display) equals
  that of the scene's white (to the eye adapted to the scene). A scene's white brighter than the
  display's can be shows as before: all day and to sunset x1.00; -2°: x0.99 (metered 19.7 cd/m²);
  -4°: x0.36 (-1.5 EV, mid grey 5.7 cd/m², was 16); -6° and below: held at x0.36 (mid grey 4.3, was 12).
  (Straight CIECAM02 below 5 cd/m² would be -4.3 EV at -6° and black at night: outside its range.)
- Colour: the shelved white balance back as a partial one: CAT02 by D x Smet 2017's share for
  coloured light, the illuminant the light on open ground. D 0.99 at +40°, 0.97 at +10°, 0.88 at
  sunset, 0.81 at -2°, 0.74 at -4°, 0.69 at -6°.

Shots: debug/viewer/compare_day.png, compare_dusk.png (before / after, dusk_street). Seen: the
brightness part dims the blue hour as intended; the colour part takes the golden hour's warmth (+10°,
+3°) and the blue hour's blue (-4°, -6°: the sky goes grey, its light being the illuminant) away:
the same reason the white balance was dropped on 2026-12-15.

**Shelved the same day** (the user: "some screens look good, some completely off ... the current
viewer model doesn't add value"). No shipped engine does either part: Godot 4 meters only (scale 0.4,
EV100 clamps -8..10), Unreal adds an artist's exposure compensation curve over the average scene
EV100, Unity HDRP its Curve Mapping; colour (white balance) is by hand in all. CIECAM02's brightness
match also stepped (nothing to -2°, a drop by -4°, flat after the 5 cd/m² hold).

## The exposure compensation curve (2026-12-16, the user: "build the curve")

src/world/ev_curve.odin, as Unreal's Exposure Compensation Curve / Unity HDRP's Curve Mapping: the
metered brightness in, extra stops out, on top of the meter. Its shape: Krawczyk, Myszkowski &
Seidel 2005's key, 1.03 - 2 / (2 + log10(La + 1)), relative to daylight (2000 cd/m²): only its change
is used, so its own tone curve (Reinhard's, why it was dropped on 2026-12-15) does not matter. Colour
untouched. Minus what the night step already gives at mid grey, never above 0. NME_EV_CURVE=off: none.

| sun | metered cd/m² | curve EV | mid grey shown, cd/m² (before) |
|---|---|---|---|
| +40 | 2390 | 0 | 18.3 (18.3) |
| +10 | 662 | -0.09 | 17.3 (18.3) |
| +3 | 177 | -0.22 | 15.7 (18.3) |
| 0 | 60.5 | -0.36 | 14.1 (18.1) |
| -2 | 20.5 | -0.55 | 12.1 (17.6) |
| -4 | 3.51 | -1.07 | 7.8 (16) |
| -6 | 0.33 | -2.26 | 2.5 (12) |
| -8 | 0.039 | -2.92 | 1.1 (8.1) |
| -12 | 0.0013 | -1.93 | 0.85 (3.2) |

Shots: debug/ev_curve/compare_day.png, compare_dusk.png. Smooth from the afternoon on, the golden
hour's and the blue hour's colours kept. At night Krawczyk's key (-4.4 EV at -12°) stayed darker than
the night step, so the curve still added there (first version: shelved/viewer_layer/ev_curve_v1.odin.txt).

**The night settled (same day; the user: "no double darkening at night, smoothly from day into a
moonless night, moonlight on top").** Krawczyk's key flattens below ~0.1 cd/m² (every night alike);
the night step alone falls on smoothly to a moonless night (mid grey 12, 8.1, 5.4, 3.2, 1.56 cd/m² at
-6, -8, -10, -12, -18°). So each model has its own range, split at CIE 191's photopic limit (5
cd/m²): above it Krawczyk's key sets mid grey (the curve takes back the night step's small share);
below it the curve holds its value there (-0.95 EV) and only the night step darkens further.
Moonlight is light in the scene: the meter reads it, and both follow on their own.

| sun | open ground lux | metered cd/m² | mid grey shown cd/m² |
|---|---|---|---|
| +40 | 74,800 | 2390 | 18.3 |
| 0 | 845 | 60.5 | 14.1 |
| -2 | 264 | 20.5 | 12.1 |
| -4 | 46 | 3.3 | 8.4 |
| -6 | 5.1 | 0.35 | 6.2 |
| -8 | 0.47 | 0.039 | 4.2 |
| -10 | 0.053 | 0.0060 | 2.8 |
| -12 | 0.0085 | 0.0013 | 1.7 |
| -18 (moonless) | 0.00069 | 0.00015 | 0.81 |

Real anchors for the light: civil twilight's end ~3.4 lux, nautical ~0.008, a clear moonless night
0.0002-0.002 (airglow and stars), the full moon 0.1-0.3. For how dark a night is shown no standard
exists: engines set it by hand (Unreal's curve, HDRP's limits, Godot's clamps), many games brighten
night for play; W&M is the one measured match. Loop: debug/ev_curve/day_night_loop.gif. Seen: from
-10° the lamps' pools go white and wide against the dark: the night round's (the lamps, the night look).

## The lamp pools at night (2026-12-16, the user: "fix the lamp pools ... they look strange from dusk";
## the windows off, the measured campfire instead)

What was wrong:
1. **The windows were far too bright**: 500 lm each (a 40 W bulb), 36 of them; the measured hearth
   gives 38.6 lm. Off for now (tools/day_cycle.py: every glow dark in the town_cycle scenes); the
   hearth of Medina-Alcaide et al. 2021 (3.07 cd, 38.6 lm, flame 1880 K, near a 1850-1900 K
   blackbody) ~9 m ahead in dusk_street's view; view fire_look looks at it.
2. **The eye adapted to the airglow, not to the fire**: the meter's log-average of a dark frame sat
   at ~0.0002 cd/m² and the fire's light (physically right: 10x the sky's at 5 m) went 3-4 stops
   over mid grey, white and wide. Added to the meter (eye_meter.slang): the eye's veiling luminance,
   CIE 146:2002's Stiles-Holladay 10 E / theta² (theta >= 1°, the line of sight the view's centre),
   from glare sources only: blocks brighter than 5x the log-average (evalglare's default) and than a
   white surface facing the sun in the sun's and the sky's light (so the day's sky and sunlit walls
   stay out: noon unchanged, 2420 cd/m²). Not drawn, only the adaptation. Moonless, fire 12.6° off
   the centre: adapted 0.0035 cd/m² (was 0.00017); the dark beyond the firelight goes black.
3. **A colour bug in the night step's saturation**: yrel (c / yrel)^e left a channel at 0 at 0 for
   any e, so a flame's light (blue 0) faded to yellow, not grey. Floored at 1e-4 (eye_apply.slang).

**The veil taken back out (the user: "we kicked this veil out already once"; the glare veil was
shelved 2026-12-15).** Now only with NME_VEIL=on, for comparisons. In its place, night only (the
user: "make sure this 50-98% band stays active only for night, don't let it mess with the current
day/dusk curve"): eye_meter.slang meters the 50-98% band of the blocks (Unreal's histogram metering;
E3k's band) below the end of civil twilight, blended by the log-average from 0 at 0.3 cd/m² (sun -6°)
to 1 at 0.03 (~-8°); above, the code path is the log-average as before (day and dusk shots within
run-to-run noise: +40° 2430 vs 2420, sunset 61 vs 57 cd/m²). NME_METER_BAND=off: the log-average.

| view | log-average | band | veil (shelved) |
|---|---|---|---|
| street, -8° | 0.032 | 0.11 | 0.051 |
| street, -12° | 0.0010 | 0.0029 | 0.0045 |
| street, moonless | 0.00017 | 0.00048 | 0.0034 |
| at the fire, moonless | 0.00015 | 0.00047 | 0.25 |

(adapted, cd/m²; debug/fire/meter_compare.png). The band lifts the night's adaptation ~3x (the veil
~20x): the dusk sky stays, the pool is a little smaller, but on a moonless night the fire-lit ground
is still wide and white: the lit area is too small a share of the frame to move a band of the
blocks much. The band does not swing with the gaze.

**The flame drawn bright, the band narrowed, the colour fade fixed (same day; the user: "go with the
prop first ... it's about lighting and color"; "ok, do it": the night exposure following the
firelight).** The prop's flame drawn at 10,000 cd/m² (a candle's measured 10,000-16,000,
amper.ped.muni.cz), its light still 3.07 cd (light_strength). The night band 95-99.5% (world.odin
METER_BAND; 90-98% and 50-98% tried: debug/fire/b50, b90, b95). The night step's colour fade now
Mantiuk et al. 2009's linear form (straight to grey, the hue kept; the power form had turned a
fading orange yellow). Shots debug/fire/v5, flame_band_v5.png: adapted 2370 (+40°), 561, 59.7 (0°),
0.30 (-6°), 0.32 (-8°: the band meters the bright twilight sky, a step up from -6°), 0.0097 (-12°),
0.0076 (moonless).
Seen: by day the flame shows (salmon at +40°: AgX's skew; white from sunset on, ~+7 stops over);
at night the fire-lit wall and ground are pale grey, no orange: near the stones (~1 cd/m², colour
kept by W&M) the picture is ~+7 stops over the adaptation, AgX's white; farther (0.01-0.05 cd/m²)
W&M's measured saturation keeps 10-30%. For orange over the pool the eye must sit at ~0.1-0.3
cd/m² (the firelit zone itself), or the fire be brighter: colour (Y >= ~0.1 cd/m²) reaches, for a
wall, r <= sqrt(2.5 I): 2.7 m at 3.07 cd, 5.5 m at Hobaiter & Dominy's 12 cd; on the ground (flame
0.3 m up) under 1 m and 1.3 m.

Earlier (the veil): the veil's line of sight. Looking at the fire (theta ~1°) the eye adapts to ~0.25 cd/m²
(stones and pool orange, the town black: as staring into a fire); 12.6° off, 0.0035 (the near
stones white: ~8 stops over mid grey, past AgX's white). Turning the camera would swing the picture
~6.6 stops. debug/fire/gaze_compare.png, debug/fire/day_night_fire_loop.gif.

## Local adaptation at night (2026-12-16, the user: "build it"; the night band taken out)

Why: one exposure for the whole frame put the firelit stones ~7 stops over it, so AgX turned them
white, and the night band (95-99.5%) only moved the whole frame. The eye adapts region by region.

The stack at night, each part once:
1. picture meter (frame log-average, the band now off: NME_METER_BAND=on brings it back) + the
   compensation curve: one value for the frame;
2. local adaptation (eye_local.slang): the eye map (8 x 8 blocks, log10 cd/m²) through a bilateral
   filter, Durand & Dorsey 2002's settings (spatial σ 2% of the width, range σ 0.4 log10), run
   separably (across, then down). In eye_apply each pixel reads it with an edge-aware upsample
   (its 4 blocks weighted by closeness to its own level: no bright rim round the flame). A region
   brighter than the frame adapts to its own level by LOCAL_K (1); darker regions keep the frame's
   (the dark stays dark). Strength 0 at and above 0.3 cd/m² (sun -6°: day and dusk unchanged,
   checked: off vs on differ only by GI noise), full at 0.03 cd/m² (~-8°);
3. AgX, unchanged;
4. the night step (W&M) and its colour fade for each pixel's own level, not the frame's: a table of
   35 curves over log10 La -6 ... +2.5 (display.odin, night_table_make, 8 ms once at start),
   interpolated per pixel. No double darkening: each region darkened once, for its level.

Found on the way: at night the HDR target's scale put the 10,000 cd/m² flame past half floats'
65504; it clipped per channel (orange -> yellow-white). The scale is now capped so 20,000 cd/m²
fits (HDR_HEADROOM_CDM2; only at night), and an overflow keeps its hue.

Result (debug/local/final/compare.png): the flame orange, a warm pool round the stones, a faint warm
tint on the near wall; bright regions dimmer than before (they adapt to their own level), the dark
unchanged. Strength 0.5 left the flame white (debug/local3), so 1 is the default.

Cost at 1440p (moonless, town): eye_local 0.05 ms, eye_apply +0.13 ms; total 4.66 -> 4.79 ms.
The first 2D filter cost 0.33 ms. Switches: NME_LOCAL=off, NME_LOCAL_K=<k>.

## Night as a tuned blue hour (2026-12-16, the user: local adaptation's look rejected)

The user: "is this a game night scene picture?" No: the eye model's night (adapted up to grey,
colour gone, the real 3 cd fire lighting a metre) is a correct, dull picture. Decided: no simulated
night to throw away later; the late blue hour picture (already dark, bluish, lights not washed out,
contrast) held and tuned into the night.

Cleaned up first (shelved/night_local_band_veil_2026-12-16): local adaptation (eye_local.slang, the
night step table), the night band (95-99.5%) and the veil code all out; eye_meter.slang back to the
plain log-average. Kept: the compensation curve, the linear colour fade, the HDR fix (the flame's
hue past half floats' top), the campfire scene with the windows off. Checked: day, dusk and night
the same as the earlier run with those layers off (mean difference 0.0-1.0 levels, GI noise).

Plan: 1 anchor picked from -6°, -7°, -8° (town_cycle_m7 added); 2 the sky held at the anchor below
it; 3 the eye held at the anchor; 4 one darkness knob, night_ev, eased in; 5 the fire physical;
6 checks; 7 the moon later, on top.

Built (world.odin, night_sun / night_ev; the user picked -7°):
- below -7° the sky is built for the sun at -7° (its azimuth kept): light, colour, ambient;
- night_ev (default -1 EV, NME_NIGHT_EV) dims that held sky's light, eased in (smoothstep) from -7°
  to -12°; the eye is held at the anchor's level (the meter's reading raised by night_ev), so the
  sky-lit world darkens and the fire, physical, stays as at the blue hour: it stands out more. A
  first try put night_ev on the exposure instead: the fire darkened with everything (debug/night);
- the moon's light is not dimmed (for later, on top); NME_NIGHT=off: the physical night.
Checked: day and dusk unchanged (GI noise); at night_ev 0 the -18° night is the -7° picture pixel
for pixel. Options -0.5 ... -2: debug/night2/night_ev_options.png; the loop:
debug/night2/day_night_loop.gif. Still held from the anchor: the warm glow on the horizon at the
sun's azimuth, and the stars faint (they rise a little as the sky dims: the night's share 58% -> 78%).

The moonless night (2026-12-16, the user: "go darker beyond -2 EV ... the warm sunset glow ... to
zero shortly after nightfall ... the brightest stars visible already at late dusk ... a smooth
separation in brightness between the skybox and the map lighting ... very dark navy, not black"):
- night_ev -3 by default (options -2 ... -4: debug/night3/night_ev_options.png);
- the drawn sky on its own curve (lib/light.slang's sky_seen, Light_Block.night_sky): from -7° to
  -10° the held sky gives way to the night's: the real airglow (NIGHT_GLOW 2e-4 cd/m² at the zenith,
  van Rhijn brighter towards the horizon, 90 km shell, 0.2 extinction a unit airmass) x
  NIGHT_SKY_GAIN 115, in Jensen et al. 2001's blue (A Physically-Based Night Sky Model: their ten
  realist night paintings average x, y 0.29, 0.28, the bluest 0.25, 0.25; the bluest used). Its
  brightness: the zenith shown at the luminance the measured eye (W&M, the physical night,
  debug/clean/sun_m18) gave the moonless sky, sRGB ~25 grey; measured: 0.244, 0.250, as aimed;
- the warm glow: gone from the drawn sky with the held sky by -10°, and from the light too (the
  held map's texels and SH turned to their luminance in the zenith's blue over the same range);
- the stars and the Milky Way: the same gain, eased in from -7° to -18° (x7.8 at -8°, x126 at -12°,
  x288 at -18° with the look's star gain); the faintest seen from Crumey's limit against the real
  sky at the real sun (a second, physical sky map, built only when the sun changes): magnitude 3.6
  at -8°, 4.4 at -10°, 5.2 at -12°, 6.3 at -18°;
- the eye: held at the anchor's level as the drawn sky turns (the meter would follow the darker
  sky); the night step and its colour fade take the anchor's light (eye push eye.y = 2^-night_ev),
  so the dimmed street keeps the blue hour's colour rather than turning grey.
Day and dusk unchanged (GI noise). The loop: debug/night3/day_night_loop.gif.

The anchor moved to -8° (2026-12-16, the user, after debug/night3/anchor_7_vs_8.png): the eye held
lower (0.027 against 0.089 cd/m²), so the measured colour fade takes more: a paler, greyer dusk going
into a bluish-grey night. The drawn sky's gain is kept relative to the anchor's eye level
(NIGHT_SKY_LA), so the navy is as bright as with -7°. NME_NIGHT_ANCHOR=<deg> to compare.

The sky and stars halved (2026-12-16, the user: the stars and the Milky Way overdone, too little
contrast against the dark): NIGHT_SKY_GAIN 115 -> 57.5, the sky and the stars together (their ratio
the real one). The top of the sky at sRGB 8, 9, 13 (was 20, 24, 32): very dark navy; x0.25 was black
(debug/night5/sky_gain_options.png). A steeper sky gradient was tried and rejected (debug/night4):
NME_NIGHT_CONTRAST and NME_NIGHT_STARS stay at 1, for checks only.

Then x0.75 (2026-12-16, the user): NIGHT_SKY_GAIN 86.25, the top of the sky sRGB 14, 17, 22. The
stars sharper: their spot sigma 0.45 px (was 0.75: ~2 px across, soft); a Gaussian this narrow
still sums to the star's light over the pixels. Twinkle (lib/light.slang's stars, NIGHT_TWINKLE,
NME_TWINKLE=0 off): each star's light times 1 + 1.4 a n, n two sines of its own phase and rates
(1.4-4 Hz: the real tens of Hz slowed to read at 60 fps), a = 0.1 airmass^1.5 up to 0.7 (Dravins et
al. 1997: scintillation grows with airmass): ~10% at the zenith, strong low down. The clock: the
shade pass's time (NME_TIME holds it). debug/night6: sharp_compare.png, twinkle.gif.
Then (the user): the sky back to x0.5 (57.5), the sharp stars kept, the twinkle subtler (strength
0.6: ~6% at the zenith, up to ~42% low down) and slower (0.7-2 Hz).

The night light made even (2026-12-16/17, the user: "shouldn't it be omnidirectional now?"): the held
-8° sky still had the twilight arch's pattern, so walls facing the sunset side were lit as by a soft
lamp. As the drawn sky turns (-8° to -10°), the light map's pattern now turns to the airglow's: even
all round, van Rhijn's above the horizon (as the drawn sky), each row's mean below; the light on open
ground kept (world.odin, night_glow_profile; the SH taken again from the map, shade.sky_sh_from now
public). NME_NIGHT_LIGHT=held: the old pattern. The white house front went 62, 82, 118 -> 35, 34, 45
at -3 EV, so night_ev -3 -> -2 (the user's pick; 48, 55, 72): debug/night7.

One night blue (2026-12-17, the user: the light, the sky and the stars one treatment; no tuning to
the old wall colour): the night light and the drawn sky neutral (the real night light, airglow and
starlight, is ~white; the blue is perception), and one per-pixel blue shift in eye_apply after the
colour fade: Jensen et al. 2001's (3.1), chromaticity towards x, y 0.25, 0.25 by the rods' share
1 - s, s 0 under 0.01 cd/m², 1 over 4, luminance kept; night only (eye push eye.z, 0 at the anchor,
1 from -10°; NME_NIGHT_BLUE=off). Measured (debug/night8): white house 48, 55, 72 -> 49, 52, 65; top
of the sky 7, 8, 10 -> 5, 7, 14; the Milky Way 54, 54, 56 -> 49, 53, 66 (silver-blue, no longer
read as yellowish); day and dusk unchanged. But the fire's pool lost its orange: the firelit stones
(~0.3 cd/m² against the held eye) are mesopic by Jensen's thresholds: 165, 94, 61 -> 148, 101, 102.

Both taken out again the same day (the user: the experiment was the light's own blue, not Jensen's
and not a vision step): the night light back to the -8° anchor sky's zenith colour; the drawn sky,
the Milky Way and the stars now take that same colour (night_light_tint; luminance kept); no blue
step in eye_apply. Checked: the light identical to the -2 EV shot before (white house 48, 55, 72,
the lower half unchanged); the top of the sky 7, 9, 11; the Milky Way 54, 54, 56 -> 43, 56, 73.
debug/night9: night_loop.gif (-8° to -18°), night_sheet.png, houses_m18.png.
The anchor moved to -9° (2026-12-17, the user; nothing else changed): the eye held at 0.0088
cd/m² (was 0.027), so the colour fade takes more: at -18° the white house 64, 61, 68 (was 48, 55,
72), the sky 6, 7, 7 (was 7, 9, 11), the Milky Way 45, 51, 59 (was 43, 56, 73): near neutral.
The sky's turn (-9° to NIGHT_SKY_DEG -10°) now spans one degree. debug/night10.
Sky gain x0.75 (86.25) the default (the user, 2026-12-17; debug/night10/gain075). Stars: the
brightest (magnitude under 2) in their own blackbody colour (3,500-10,000 K), not the night light's;
softened by the air, sigma 0.55 px overhead growing with airmass^0.3 to ~1 px at the horizon (a
stand-in: real seeing is arcseconds). Result: the softening shows; the own colours barely do (the
brightest stars still blue-white, e.g. 162, 173, 188 -> 206, 214, 225): the night colour fade greys
them (eye at 0.0088 cd/m²) and AgX whitens their cores. debug/night11/stars_compare.png.
Then the brightest stars' own colour skips the night colour fade (the user, 2026-12-17): stars()
gives the own-coloured part's luminance, sky_seen its share of the pixel, scene_shade passes it in
the sky's alpha (0-1), eye_apply lerps W&M's saturation to 1 by it. Result: works, but shows on few
stars: only magnitude < 2 are own-coloured (~a dozen in the sky), while the stars that look bright
are mostly magnitude 2-4 lifted by the x14 gain; 74 pixels changed in the Milky Way view.
debug/night12/stars_compare.png.
The own colour then to magnitude 3.5 (fully under 2.5; the user, 2026-12-17): the bright stars lose
the night blue, a few turning warm white (e.g. 138, 151, 170 -> 147, 150, 160); 301 pixels changed in
the Milky Way view, the rest of the frame unchanged. debug/night13/stars_compare.png.
Replaced the same day (the user: "an ultra simple solution"): the HDR stars all in the night
light's colour again, no fade skipping; scene_shade marks a sky pixel where a star brighter than
magnitude 3.5 gives over half its light (alpha 1 + its colour), and eye_apply, after AgX and the
fade, keeps the pixel's brightest channel and sets the star's blackbody hue (#C9D9FF to #FFC489).
The orange ones now read orange (e.g. 109, 114, 133 -> 138, 118, 105); ~400 pixels in the Milky Way
view, the rest of the frame unchanged. debug/night14/stars_compare.png.
Overdone (the user): the night's colour fade now applied to the painted colour (only AgX's
whitening undone): e.g. 138, 118, 105 -> 130, 120, 114. debug/night15/stars_compare.png.
The bright stars' x1.4 widening (mine, magnitude under 2) dropped (the user): all stars sigma 0.55 px
overhead, to ~1 px low down; their brightness alone widens what is seen. debug/night16.
Then (the user): sigma 0.45 px overhead again (to ~0.8 px low down), and the painted hue at 60%
(e.g. an orange star's top 238, 210, 191 -> 230, 215, 206). debug/night17/stars_compare.png.
The hot end then 30,000 K #9BB0FF (the user; was 10,000 K #C9D9FF): the blue ones only slightly
bluer (e.g. 157, 158, 165 -> 147, 149, 161; ~80 pixels): the 60% hue and the night fade leave
little of a blue. debug/night18/stars_compare.png.
Stars' edge steeper (the user, "b": smaller stars): exp(-(r^2/2s^2)^1.5) for the Gaussian, light
kept; the bright stars visibly smaller, the faint ones about as before (star pixels over the sky
-13%, 3790 -> 3302). Not yet checked moving: a sharper star can shimmer between pixels. debug/night19.

## Checks when built

- Day: NME's eye frame vs Cycles rendered with AgX Base at the same exposure.
- Day: W&M's retargeting close to identity (the frame with and without it).
- Dusk and blue hour: the sunlit wall and the sky's glow keep their tint, nothing clipped flat.
- Night: brighter and less contrasty than plain exposure would give, colours fading by measured
  saturation; no step as the view turns (nothing metered per frame).

## The moon in the tuned night (2026-12-17)

The user's go on the plan: the moon's light real and undimmed on top of the tuned moonless night (a
full moon's eye, ~0.01-0.03 cd/m², about the held -9° eye's 0.0088). sky_build at night builds the
held sky without the moon (darkened, evened, coloured as before), then adds the moon's own light by
direction: the real sky with the moon less the real sky without it (its sky's pattern, brighter
round the moon; its phase from the real sun); the key light (beam, shadows) the moon's; its disc lit
by the real sun. The drawn night sky keeps the moon's part (the light map over its airglow part,
night_look.z = K x the darkening; 0 with no moon). Faint stars fade by the existing limit (to 4.9).
Scene courtyard/town_cycle_fullmoon.json (m18 with town_night's sun -27° and moon +25°);
run_town.bat moon. Moonless pixel-identical. Full moon (street view): white house 64, 61, 68 ->
92, 87, 96; ground 1 -> 20; the top of the sky 12, 13, 15 -> 149, 148, 147 (the moonlit sky at
about mid grey: grey through the night colour fade, a wide glow round the moon). debug/moon1.
The default launch (run_town.bat, the user): town_cycle_fullmoon.json with NME_MOON=off, F4 bringing
the moon in (the moonless m18 file has none: F4 had done nothing there); run_town.bat moon starts
with it on. The star limit's real sky now honours the moon off (sky_moon). Checked: the default
launch against m18, the lower half identical, 446 star pixels differ (twinkle phase / the real sun at
-27°), mean 0.005; F4 brings the moon (the top of the sky 149, 148, 147).
The moon's light (beam and sky) in the night light's colour (the user: "too yellow"), luminance kept:
white house 92, 87, 96 -> 88, 89, 106; the top of the sky 149, 148, 147 -> 133, 150, 174. Strength
unchanged: 0.187 lux facing it (25° up), on open ground 0.079 lux the beam + 0.028 the moon's sky,
0.0379 -> 0.145 lux (x3.8, +1.9 EV); moonlit ground on screen 1 -> 19, shadowed 1 -> 2.
debug/moon3/moon_colour.png.
Then (the user): the moon's light x0.5 (NIGHT_MOON_GAIN, NME_MOON_GAIN) and its colour half way from
its own to the night light's (NIGHT_MOON_TINT 0.5, NME_MOON_TINT): open ground 0.145 -> 0.091 lux
(x2.4 the moonless 0.038, +1.3 EV); moonlit ground 19 -> 9, white house 88, 89, 106 -> 78, 75, 86,
the top of the sky 133, 150, 174 -> 96, 105, 119 (blue-grey). debug/moon4/moon_half.png.
The moonlit sky checked against Krisciunas & Schaefer 1991 (tools/moon_sky_check.py, debug/moon_ks;
the physical sky, full moon 25° up, the moon's part = with it less without it): from ~30° off the
moon on, NME within ~10% (e.g. 41°: 0.0099 vs 0.0093-0.0108 cd/m²; the zenith 0.0031 vs 0.0029-0.0035);
nearer, NME brighter: x1.3 at 27°, x1.9 at 18°, x3.6 at 9°, x4.4 at 5° (a wider aureole: our haze 1
against K&S's Mauna Kea fit). The moonlit ground (0.1075 lux) about as bright as that sky.
Then (the user, "a: tighter halo"): the moon's sky and beam built in clear air, haze 0.2 (aerosol
optical depth 0.02, K&S's Mauna Kea; NIGHT_MOON_HAZE, NME_MOON_HAZE; the held night and day keep the
scene's haze 1). Its table baked once, 8.7 s (data/sky/..._haze0.2_...). K&S again (debug/moon_ks2):
x1.3 at 5°, x1.1 at 9°, x0.7-0.8 from 18° to 54° (vs k 0.17-0.25), x0.9-1.0 beyond. The beam a
little stronger through the clearer air: 0.187 -> 0.223 lux facing it. On screen (gain 0.5, tint
0.5): the glow at 2 moon radii 190 -> 115, at 8 radii 104 -> 62; the sky top-left 54 -> 49; the
moonlit ground 9 -> 10. debug/moon5/halo_compare.png.
The moon back at its physical strength (NIGHT_MOON_GAIN 1; the user, with the clear-air halo): open
ground 0.150 lux (moonlight 0.112); moonlit ground 39, white house 130, 129, 139, the sky away from
the moon 92, 101, 113, the glow at 2 radii 177, 183, 193. debug/moon5/moon_full_dusk_street.png.
The moon moved to 45° (the user; azimuth kept, the sun opposite, 43° under; town_cycle_fullmoon.json
from day_cycle.py; the 25° file in shelved/night_v1_2026-12-16): 0.256 lux facing it, open ground
0.150 -> 0.240 lux (moonlight 0.18); the street lit almost all over (ground 34 in both halves, was 39
lit / 5 shadowed), white house 130 -> 103 (its front no longer faces the moon's side), the sky away
from the moon 92, 101, 113 -> 62, 71, 86. debug/moon6/moon45.png.
Too bright (the user; white card 0.069 cd/m² physically, shown at 45% of white; the eye held at the
moonless anchor 0.0087 against the moonlit scene's own 0.0137 cd/m², +0.66 EV). Both ideas built
(2026-12-17), both on: a, the moon dimmed by the night's darkening too (f, -2 EV; NME_MOON_DIM=off:
real); b, the eye held at the anchor's level or the moonlit scene's own, the higher (night_la_scene;
NME_MOON_EYE=off). With a, the moonlit level (0.088 lux -> 0.005 cd/m²) is under the anchor's, so b
changes nothing: a + b = a, pixel for pixel. Card (sRGB): now 173, 178, 191; a 109, 113, 129; b 146,
152, 168. Ground 34 / 8 / 22, white house 103 / 75 / 74, sky top 111-137 / 48-59 / 80-110; moonless
63, 64, 75 card, ground 1. debug/moon7/compare.png.
The moon's light back in the night light's colour (NIGHT_MOON_TINT 1, as the stars and the sky; the
user). debug/moon7/colour_compare.png, ab_night_colour_up.png.
Default now b only (the user: "check b"): the moon real, the eye follows it; a with NME_MOON_DIM=on.
The moon's light back in its own colour (NIGHT_MOON_TINT 0; the user, with b). The tint never touched the
disc (drawn from its own colour always): only the light and the moon's glow in the sky.
The disc tinted too (the user): NIGHT_MOON_TINT now sets the disc's colour as well, luminance kept.
a again (the moon -2 EV, NME_MOON_DIM=off: real), its own colour (light and disc), the moon's air haze 0.5
(AOD 0.05, a clear rural night; 0.2 before, Mauna Kea; the user). debug/moon8/haze05_*.png.
Haze back to 0.2 (the user), a kept.
The moon's colour by the stars' rule (the user): its own colour x the night light's (zc), luminance kept,
for its light, its sky glow and its disc (NIGHT_MOON_TINT 1; 0 its own). Was a blend towards zc. Street:
card 113, 112, 120 -> 105, 114, 131; sky top 49, 51, 55 -> 48, 54, 65; the disc stays white (clipped).
debug/moon9/compare.png.
The moon's disc under white and a new face (the user, 2026-12-17). eye_apply draws the disc: its mean at
the look's night_lights (0.25 of white, 13 Dec's) x its face's albedo, in its light's colour, over the
sky behind it (scene_shade takes the disc's light out of the HDR in the eye mode; the pixel's alpha
-10 - albedo x lit, was -40000; the rim's coverage by angle). Face (light.slang moon_albedo): the near
side's maria and craters at their real latitudes and longitudes, on the sphere: 40 overlapping caps
(Procellarum joined to Imbrium, Insularum, Nubium), ragged, their own flows; the highlands mottled
with young crater specks; ray craters Tycho, Copernicus, Kepler, Aristarchus, Proclus, Anaxagoras,
Stevinus (rays), Langrenus, Theophilus; detail finer than ~2 pixels fades. Disc at 1600x900: mean sRGB
119, 138, 163, top 145, 167, 197 (was 255). Street and moonless pictures unchanged. debug/moon10.
The moon back in its own colour, disc, sky glow and light (NIGHT_MOON_TINT 0; the user: the blue shift
for the starry sky and its light only), and the disc brighter, its mean at 0.5 of white (MOON_DISC_MEAN,
world.odin; was the look's night_lights 0.25, which still scales eye_apply's drawn halo). Disc at
1600x900: mean sRGB 198, 180, 161, top 242, 221, 197. debug/moon11/compare.png.
Review fix 1 (the user, 2026-12-17): the drawn moon halo (eye_apply, 13 Dec's: the look's moon_halo
0.25 x night_lights 0.25, x^-1.3; still on since, though reported replaced: my error) removed, the
look's moon_halo with it; only the air's halo. The moon's air back to the scene's haze 1 (AOD 0.1).
Glow above the far sky (sRGB) at 1.5 / 3 / 6 / 12 radii: drawn + haze 0.2: 77 / 61 / 44 / 28; haze 0.2
alone 54 / 49 / 39 / 27; haze 1 alone 130 / 121 / 94 / 53. Street sky top 109 (49 at haze 0.2).
debug/review/halo_compare.png.
Review fix 2 (the user): the look's moon_grey (13 Dec's: the disc 30% greyed, still on) removed: the disc in the moon's own colour.
Review fix 3 (the user): the night sky's gain absolute, 8.41 x the airglow (was 86.25 x the anchor's eye level / the -7° anchor's: the same at -9°, hidden; the anchor now moves the sky's brightness on the screen too).
Review point 4 (the user): CURVE_EYE_DOWN (0.3 log10, E3i's, unverified: the night step's scene side
judging pixels under half the adapting level by an eye adapted to half it; the display side has La = L
since 2026-12-15) on vs off (NME_CURVE_EYE_DOWN=off, the comparison's switch). Mean diff / white house /
shadow side: sun +3° 4.2 / 185 -> 188 / 112, 91, 73 -> 97, 84, 72; -4° 5.0 / 114, 132, 158 -> 133, 149,
170 / 48 -> 53; moonless 16.5 / 64 -> 78 / 7 -> 13; full moon 24.9 / 76 -> 89 / 11 -> 19, ground 8 -> 14.
debug/eye_down/compare.png. Default unchanged (on).
Review fix 4 (the user): the floor removed (W&M's La = L on both sides); the night brighter as debug/eye_down/compare.png's right column. NME_CURVE_EYE_DOWN gone.
Review cleanup (the user, 2026-12-17; no picture change: night, full moon, the moon's sky and -12°
pixel-identical; day and -4° within the meter's run-to-run noise, 60 frames: 0.7 / 2.6 against 1.2 /
2.7 between two runs of one build). Gone: b (night_la_scene, NME_MOON_EYE); the moon's tint and gain
(NIGHT_MOON_TINT, NIGHT_MOON_GAIN, night_moon_light / _tint; the moon its own light, dimmed by
moon_dim); NIGHT_STAR_SCALE, NIGHT_SKY_CONTRAST (and its pow a sky pixel); the switches NME_NIGHT_ANCHOR
(NIGHT_ANCHOR a constant), NME_NIGHT_LIGHT=held, NME_MOON_HAZE, NME_MOON_GAIN, NME_MOON_TINT,
NME_NIGHT_STARS, NME_NIGHT_CONTRAST; Eye_Params' white balance rows (prm renumbered: [1] the Milky
Way's tint, [2] the moon disc's colour, [3-11] the curve); the look's night_lights, adapt_up,
adapt_down, meter; EYE_UP. The night's real sky built once (night_real, sky_build) for the star
limit and the moon's light (was built twice); the night tint once in sky_seen; ev_curve's cache a
flag. Stale comments fixed (eye.slang, eye_apply, stars()). Sources before: shelved/pre_cleanup_2026-12-17.
Twilight correction (the user, 2026-12-18: "set the values to the reference point and move on"):
shared/shade/atmosphere.odin's twilight_fix scales the sun's light (sky and disc) to the measured
median on open ground: x1 at +6°, 0.741 at 0°, 0.640 at -2°, 0.527 at -4°, 0.586 at -6°, 0.819 at
-8° (log-linear between, held below). sky_probe: 626 / 169 / 24.4 / 2.99 / 0.387 lux, the median's.
Picture (debug/twilight_fix/compare.png): twilight nearly unchanged (the meter re-exposes; -2°
mean 106 -> 102); the night 10-15% brighter (the eye held at the darker -9° sky, while the moon,
airglow and fire keep their light): full moon house 54 -> 63, sky 61 -> 71; moonless sky 21 -> 25.
Colour correction (the user, 2026-12-18: "tune it to measured values"): shared/shade/atmosphere.odin's
colour_fix, a factor a channel on the sun's light (sky and disc), the open ground's luminance kept,
to Spitschan 2016's mean chromaticity (rural and city; the rural left out +8° to +1° and +12°, the
city from -8°); 1 at +40°, held below -8° (debug/white_card/colour_fix.txt). sky_colour_check: the
measured xy at every knot, lux unchanged. Picture (debug/colour_fix/compare.png): bluer and cooler
from +3° down (-4° house 175,187,202 -> 161,189,218); the night light bluer (held at -8°'s colour).
The physical moonless night (NME_NIGHT=off, NME_GI=on, star_gain 1: courtyard/town_cycle_m18_physical.json)
against the tuned: debug/colour_fix/moonless_physical.png.
Colour correction rolled back (the user, 2026-12-18: "those measurements are really off ... looks much worse"); the code: shelved/night_v1_2026-12-16/atmosphere_with_colour_fix.odin.txt. The twilight brightness correction stays.
The reference's night sky colour (the user, 2026-12-18, the RDR2 night: its upper sides sRGB 5, 21, 43,
CIE xy 0.197, 0.191; Jensen's bluest 0.25, 0.25; NME's sky had been 0.297, 0.310): the drawn sky in
NIGHT_SKY_XY (light.slang's sky_seen, Light_Block.night_look.xw; its luminance kept; the stars, Milky
Way and the scene's light keep the night light's colour). Through W&M's colour fade it barely showed
(25, 26, 29 -> 28, 29, 33), so (the user: "keep colour out of fade") eye_apply skips the fade on sky
pixels (the Milky Way on them too; the stars' paint still fades): moonless sky top 0, 30, 60 (the
reference's hue, ~1.4x its level), full moon 56, 75, 99. debug/ref_sky/compare_nofade.png. Rollback:
shelved/night_v1_2026-12-16/{world_before_ref_sky_colour.odin.txt, light_before_ref_sky_colour.slang,
eye_apply_before_sky_unfaded.slang}.
The drawn night sky dimmed to the reference's level (the user, 2026-12-18: "dim the sky to 1/1.4"): NIGHT_SKY_DIM 0.68 of its light (the stars keep the gain), moonless top 0, 30, 60 -> 0, 21, 43. Rollback: shelved/night_v1_2026-12-16/world_before_sky_dim.odin.txt.
Stars and Milky Way unaltered (the user, 2026-12-18): the reference's sky colour and dim rolled back
(NME's own: the -9° zenith blue, gain 8.41; the sky still out of the fade). The stars' night tint, the
brightest stars' 60% paint after AgX (and its fade) and the Milky Way's night tint removed; each star
its own blackbody colour in its light (30,000 / 6,000 / 3,500 K, luminance 1; was faint tints
0.92-1.08); the stars and Milky Way out of the fade (sky pixels). Twinkle kept. At today's gains (stars
x21) AgX whitens the bright ones (40 brightest: saturation 0.02); at gain 1 their colours show
(0.23: 59, 80, 124 to 146, 105, 70). debug/own_sky/natural_compare.png. Backups: shelved/night_v1_2026-12-16/
*_with_star_paint.*, *_with_ref_sky.*.
The night gain live (the user, 2026-12-18: "let me play with it in the bat scene"): the look's sky_gain (default NIGHT_SKY_GAIN 8.41) on the drawn sky, the stars and the Milky Way, star_gain on top; courtyard/town_cycle_fullmoon.json's look: sky_gain 5, star_gain 1 (edit while run_town.bat runs). Before: shelved/night_v1_2026-12-16/town_cycle_fullmoon_before_look.json.
The user's menu picks as defaults (2026-12-18, debug/town-20261218-003920): sky gain 2 (sky, stars,
Milky Way), star gain 1, night -2.5 EV, moon haze 0.2, disc 0.5 of white, moon drawn 3.5°, twinkle 0.6
(NIGHT_SKY_GAIN, LOOK_DEFAULT, NIGHT_EV, NIGHT_MOON_HAZE; the bat scene's look block removed). New
levers: star softness (NIGHT_STAR_SIGMA, 0.45 px overhead, growing to the horizon as before), the
moonlight's gain (NIGHT_MOON_GAIN, on its sky glow and its light, on top of the night's dimming), the
moonlight's and the disc's blue shift (NIGHT_MOON_BLUE, MOON_DISC_BLUE: towards night_light_tint,
luminance kept; 0 by default). The moon glow's rings in the shot: none in the frame (dithered; a
sector's mean falls smoothly), the viewer's.

GI switch in the town menu (2026-12-18): the probes are made whenever the scene file has GI (gi_built), the night rule only starts them off; world.gi_set switches live (probes restart from black). Menu GI on at night = NME_GI=on (mean diff 0.13 of 765).

GI at night, 2026-12-19 (the user: bands and dancing blotches with the menu GI on): gi_gather stored the light in half floats in physical units; at night (~1e-7 W/m2/sr) they fell in the halves subnormal steps (~6e-8, 20% a step): bands on boxes, dots on plaster, flicker as the rays turn. Now stored times the frame exposure (light.display.y) and divided back in scene_shade: night bands gone, run-to-run 2.1% -> 0.8%; day within run noise. E3j blotches/flicker were likely this. Backups shelved/levers_2026-12-18/*_before_*scale*.

2026-12-19: defaults = the user menu picks (debug/town-20261219-012352): star gain 1.25, star softness 0.5, night -2 EV, moonlight gain 0.3, moonlight blue 0.5, disc 0.7, disc blue 0.3 (sky gain 2, haze 0.2, size 3.5, twinkle 0.6 unchanged). Horizon line: in the pixel row under 0.01 deg up, the moon sky part (sky_seen ms) read the map blended with its row under the horizon (the even light from below) -> a bright blue line; now read just above that row. GI at night: not made at all again (the user: still buggy, little value); the gather precision fix kept. Backups shelved/defaults_2026-12-19.

Performance pass 2026-12-19: AgX LUT as float4 (eye_apply 0.56 -> 0.53 ms, picture the same within float order). Lamp skip (lights.odin light_faint): a light is left out while a mid-grey surface 1 m away gains under 0.5% of the eye level (back at 0.75%); measured (GI off) at share 0.003 no pixel past 2 levels, 0.01 max 6 in 0.01%; skipped from about sun +2 deg up. Day frame 8.41 -> 6.27 ms (sun 40), 8.34 -> 6.36 (sun 6); night unchanged. NME_LIGHT_SKIP=off|log. Aside: by day at low sun GI run-to-run noise is mean 4.2 levels (max 41) at sun 6.

GI surface probes, step 1 (2026-12-19; NME_GI_SURFACE=on, default off): one probe a gather texel on the visible surface, a cosine ray a frame (gi_trace; the grid only for the second bounce), stratified over 64 frames, reprojected by depth and normal, filtered over 4 texels on the same surface (gi_surface, gi_surface_filter). Sun 6 dusk_street against a 256-ray reference: mean error 3.8 (old grid 8.0), run to run 0.5 (old 2.4), frame to frame 0.26. Cost +1.9 ms (gi_surface 2.2 + filter 0.46 in place of the gather 0.74). Next: a world cache to replace the grid (1.07 ms), fewer rays a frame. Backups shelved/gi_surface_2026-12-19.

GI world cache, step 2 (2026-12-19; with NME_GI_SURFACE=on): a hash table of 262144 cells (0.5 m near the eye, doubling past 6 m, by the axis faced; lib/gi_wcache.slang) gives the surface rays their second bounce; a cell asked for in the last 2 frames traces 1 ray a frame (its hits read the cache: more bounces), kept over 64; freed after 120 frames unasked. The probe grid is not traced. Mean error vs 256-ray references: sun 40 1.74 (old 4.68), sun 6 4.13 (old 8.01), sun -2 2.32 (old 7.36); frame to frame 0.20. Frame: sun 40 7.39 ms (old 6.46), sun 6 7.28 (6.41), sun -2 8.10 (7.01). Cells 0.25 m / 2 rays: error 3.84 but the cache 2.66 ms. Backups shelved/gi_wcache_2026-12-19.

GI checkerboard (2026-12-19): half the surface texels trace each frame, alternating 8x8 blocks (a thread group; texel by texel saved only 0.42 ms, waves idle half their lanes); NME_GI_CHECKER=off: all. gi_surface 1.70 -> 1.12 ms. Frame: sun 40 6.75 ms (old GI 6.46), sun 6 6.65 (6.41), sun -2 7.45 (7.01). Mean error vs references unchanged: 1.68 / 3.97 / 2.31 (old 4.68 / 8.01 / 7.36); frame to frame 0.15. No block pattern seen standing or walking.

GI default (2026-12-19, the user): surface probes + world cache + checkerboard; NME_GI_SURFACE=off the old probe grid; NME_GI_REF still the grid gather check.

Probe grid removed (2026-12-19, the user): gi_place/rays/depth/update/need and lib/gi.slang deleted, gi.odin rewritten (no cascades, no read-back), scene_ao gone (only the grid gather used it), bindings renumbered (lib/gi_common.slang). gi_gather left for NME_GI_REF (its bounce now the world cache, which runs too) and NME_NIGHT_AO. Picture vs the last default at sun 6: mean 0.39, the same as run to run (0.37); frame 6.63 ms (6.65). Old code: shelved/gi_grid_2026-12-19.

GI at night built, kept off (2026-12-19, the user: "build it, keep off"): the F1 switch brings it in. Moonlit night, dusk_street: frame 5.56 ms off, 8.64 ms on (wcache 0.54, surface 1.44, filter 0.49); on vs off mean 3.5, 11.7% of pixels over 4 levels (mostly the moon-lit house and the ground brighter); frame to frame 0.03; the menu switch draws as NME_GI=on (0.01).

GI direct-light cache (2026-12-19, the user: "build it"): world-cache cells keep the sun and lamp visibility (gi_wcache traces a jittered point a frame, kept over 32); GI ray hits shade sun and lamps with it, no shadow rays (NME_GI_REF still exact). gi_surface 1.10 -> 0.92 ms, gi_wcache +0.03-0.09 (night +0.29). Frame: sun 40 6.75 -> 6.57 ms, sun 6 6.63 -> 6.55, sun -2 7.45 -> 7.32, night GI on 8.64 -> 8.46. Error vs references: sun 40 1.68 -> 1.89, sun 6 4.12 -> 4.25, sun -2 2.31 -> 2.31; no visible change (upper walls under the eaves a shade darker). Jitter 0 vs 0.5 cell: same. Backup shelved/gi_direct_cache_2026-12-19.

Direct-light cache reverted (2026-12-19, the user: no reason to keep it if it lags): its visibility lagged moving objects and the sun by up to 32 frames and new cells started from one jittered sample. Built version kept in shelved/gi_direct_cache_built_2026-12-19.
Motion check (dusk, walk at fixed dt, frame 300 vs a still shot at the same clock 4.784 s): camera mismatch alone 1.00 (GI off); GI on 2.65. Unchanged by: no second bounce 2.59, no checkerboard 2.58, filter radius 6 2.64, fixed world-cache cell size 2.54, random instead of stratified rays 2.64. History 16 frames 3.24, 8 frames 4.05. A still shot with random rays differs from the stratified still by 1.51: while moving, the stratification is lost (each texel takes its history from others), so the picture shows the plain noise of ~64 random rays, and the bilinear reprojection turns it into blotches larger than the filter.

GI surface cells (2026-12-19, the user: options 1 + 5): the light kept on the objects in hash-table cells (lib/gi_cells.slang: a square of an instance face in its own frame, 0.25 m near, doubling past 8 m, by depth slab; the ground in world space), 1 ray a frame a seen cell (8 while young), a long mean (1024 rays) restarted by a 32-ray short mean on a change, smoothed with its 8 neighbours on its plane (gi_cells_smooth), read by the gather from the 4 cells round each texel (new-size cells faded in over the old size), then a stateless same-surface screen filter (gi_filter). Replaces the screen probes and world cache (shelved/gi_screen_probes_2026-12-19). Frame: sun 40 6.35 ms (screen probes 6.75), sun 6 6.25 (6.63), sun -2 7.09 (7.45), night GI on 8.21 (8.64). Error vs references: 1.86 / 4.25 / 2.72 (screen probes 1.68 / 4.12 / 2.31). Motion: freezing the cells changes the frame-to-frame difference while walking by nothing measurable (0.349 vs 0.356): the cells add no flicker; the old reprojected history is gone. Option 5 (scene_ao) made the error worse at every radius (none 4.6, 0.25 m 5.0, 0.5 m 5.7, 1 m 7.1): off by default, NME_AO=<m>. Found on the way: the cells first changed size as the eye moved (blotches; fixed by the fade), a 128-ray mean nudged cells ~1.5% a frame (long mean), light bled under overhangs (same-plane test).

2026-12-19 (day, the user: blotches in motion, light jumping between shade and sun, the sun disc): (1) the sun disc drawn at the moon's drawn size (look.moon_drawn, 3.5 deg; it was its true 0.53 deg; its light the same; shadows keep angular_size). (2) The jumps are the picture meter, instant by design (adaptation over time shelved 2026-12-14): on a walk through house shadows with the view swinging, up to 0.7 stops a frame with GI on and off alike; with GI the range is 4.1 stops (GI off 2.9: the shade darker, rightly). The GI's own share of the meter's wobble was up to 0.22 stops a frame: a surface coming into view had no light for a frame (its cells made by the gather, traced the next frame). Fixed by gi_gather_mark (the cells under the screen made before gi_cells; 0.05 ms): now up to 0.09. (3) Blotches: with the exposure fixed (NME_METER=ground) a walking frame is 0.8 levels from the settled one (GI off: 0.00); fresh cells at a still eye settle in ~10 frames. Tried, no gain: 5x5 cell smoothing, a shorter fade between cell sizes, one cell size; 64 rays young: 0.68 but more flicker and +0.6 ms walking. Measuring note: walking-vs-still diffs need NME_METER=ground, else the meter's lag dominates.

2026-12-19 exposure band (the user: the exposure jumped between shade and sun; games keep it in a narrow range): the picture meter now clipped (eye_meter: a histogram of the 8x8 blocks, the mean of those between 10% and 90%, as Unreal's) and held within 1 stop of the scene's own level (eye_adaptation: an 18% card on open ground, i.e. incident metering; METER_BAND_EV, NME_METER_BAND). Walk through house shadows, view swinging (town_cycle_40): exposure range 4.13 stops, steps up to 0.69 a frame before; clipped alone 3.48 / 0.39; clipped + band 0.05 / 0.016. The street's pictures meter 0.9-4.4 stops under the scene's level (median 2.1): the band holds them at its low edge 95% of the walk, so shaded views show darker than before (up to ~1 stop at the median), open views as before (dusk_street 0.55 levels). Night and sun -12 unchanged (0.00: past -10 deg the night anchor replaces the meter); sun -6 0.90 levels.

2026-12-19 fixed day exposure (the user: "switch to fixed", after seeing the brightness move 0.7 stops by tilting the camera from sky to the sunlit courtyard; the colour measured unchanged, hue 31-32 deg): METER_BAND_EV 0, the exposure the scene's own level (an 18% card on open ground). Found on the way: with a level that never changes meter_apply returned before ever setting the exposure compensation curve (ev_curve), so a fixed level showed without it (sun -6: ~1 stop off); now it sets the curves on its first reading (meter_set). Against the free meter: the open street view at sun 40 shows 0.87 stop darker (the picture meters under the open ground), sun -6 the same (2.25 levels), the night and sun -12 identical. NME_METER_BAND=<stops> brings the meter back.

2026-12-19 day white (the user: the fixed day too dark, "the maximum realistically correct brightness back in the mid-day light"): ev_curve.odin day_white_ev, +1 EV in daylight (la 2000 cd/m2 and up), log-linear to 0 at 5 cd/m2: the brightest exposure that clips no real surface, a 90% white (the card) turned to the sun just under the top (~97%). Sun 40: card 215 -> 238/255, paving 74 -> 117 (the free meter had shown 236 / 111), 0.8% of pixels >= 250. Sun 6 +0.56 EV, sun 3 +0.28, sun -2 +0.11; sun -6 0.78 levels; night and sun -12 identical.

2026-12-19 blue-noise ray offsets (the user: option 1 of the denoising review): each surface cell's Cranley-Patterson offset read from a 64x64 two-channel void-and-cluster mask (tools/blue_noise.py -> shaders/lib/blue_noise.slang) at its place on its face, shifted per face/level/slab, instead of a hash: neighbouring cells sample other parts of the hemisphere on the same frame, so the 3x3 smoothing cancels their errors. Sun 6 vs a new 256-ray reference (ref6_fix, today's exposure): after 30 frames 2.53 -> 1.99 (30-px blur 1.57 -> 1.06), settled the same (1.38); still eye after 10 frames 2.30 -> 2.13, 40 frames 1.42 -> 1.31 from settled; the walk through shade unchanged (1.37 vs 1.43, within run-to-run); cost none (gi_cells 0.85 ms). Visible: young cells on the white house no longer patchy (debug/gisurf/bn_compare.png).

2026-12-19 option 2 of the denoising review, tried and reverted (built version in shelved/gi_shrink_2026-12-19/built): each cell's ray variance tracked, its smoothed light shrunk towards its parent (next coarser level) by James-Stein / inverse-variance weights. Walk through shade (11 m/s) vs settled: 1.43 without, 1.94 shrinking to the parent as exact, 1.61 with the parent's own noise counted; still eye 10 frames 2.13 -> 2.42; settled and 30-frame sun 6 unchanged; +0.05 ms. On a walk the parent was seen as briefly as the child, so it is no smoother. Also measured: the bounce is not the walking difference (1.46 without it); at the free camera's own 4 m/s the walking frame is 0.81 from settled (0.61% of pixels over 8 levels), at 11 m/s 1.43.

2026-12-19 option 3 of the denoising review, tried and reverted (built code in shelved/gi_atrous_2026-12-19/built): an a-trous screen filter (5x5 B3, taps 1..16 apart) guided by noise. Against the old filter (fast walk / 4 m/s walk / still 10 frames / sun 6 settled / 30 frames, mean levels from settled or the 256-ray ref): old 1.46 / 0.79 / 2.10 / 1.38 / 2.00; SVGF luminance weights sigma 4: 1.38 / 0.75 / 2.20 / 1.36 / 1.94; sigma 16: 1.39 / 0.73 / 2.03 / 1.38 / 1.76; sigma 64: 1.27 / 0.68 / 1.83 / 1.42 / 1.70; no weights (plain surface blur): 1.09 / 0.53 / 1.55 / 1.64 / 1.75; blur by relative noise: ~1.0-1.2 / 0.53-0.57 but settled 1.58-1.62; old filter + wide passes by cell youth: settled kept (1.39) but walks worse (0.75 -> 1.43: a wide blur mixes light from far parts of one surface). Cost +0.31-0.35 ms. Every wide blur that removes the moving blotches also removes real shading across a surface; the one without loss (sigma 16) gains 5-12%. Found on the way: settled cells at a low sun measure a few % noise (one ray's light varies ~3x its mean); a statistical change test changed nothing measurable.

2026-12-19 GI blur switch (the user: "let me check the best version you found"): option 3's plain surface blur (gi_blur, 5 a-trous passes) kept as a switch in place of gi_filter: F1 menu "GI blur", NME_GI_BLUR=on; off by default (as before: 0.44 from the previous build, run-to-run). On: sun 6 settled 4.15 -> 4.91 from the 256-ray check (gi_compare). Shots: debug/gisurf/blur_compare.png.

2026-12-19 cleanup: the GI blur switch removed (the user: square patterns more visible than the blotches, and slower). The picture meter removed (with the exposure fixed its reading was thrown away every frame): exposure_apply takes the scene's own level directly; pictures identical (day, sun 6, sun -12, night: max 2 levels). NME_METER, NME_METER_BAND, NME_GI_BLUR gone; eye_meter.slang gone (shelved/meter_removed_2026-12-19). ReSTIR GI noted in README as a future to-do.
