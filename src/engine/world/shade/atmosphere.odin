package shade

// E3f: the sky, from the air itself (NME's own; it replaced Godot's procedural sky in NME on
// 2026-12-12). A physical atmosphere, computed on the CPU once whenever the sun or the weather
// changes, never a frame: the sky's light every way (a sky-view map the shaders read), the sun's
// light reaching the ground (its colour and strength), the sky's ambient light (SH) and the light
// on open ground (the exposure meter's).
//
// The model (published, implemented here): Rayleigh scattering by the air, Mie scattering and
// absorption by haze, ozone absorption (the blue of the blue hour), single scattering marched
// along each view ray with the sun's light reaching each point through the air (the earth's
// shadow included: the twilight's light comes from the sunlit air above), and many-times scattered
// light by Hillaire's approximation (2020, "A Scalable and Production Ready Sky and Atmosphere
// Rendering Technique": isotropic, from a small table over height and the sun's angle). Air and
// ozone coefficients as there (Bruneton's, Earth at sea level). Haze: aerosols, `haze` × an optical
// depth of 0.1 at 550 nm (a clear day; 0.3: very clear, 3+: hazy), scale height 1.2 km,
// single-scattering albedo 0.9, Ångström exponent 1.3 (bluer light scattered more); clouds come as a
// layer over this.
//
// Units: the engines' (Blender's W/m², 31,831 lux each: sun energy 1 = 100,000 lux).
//
// 2026-12-15 (the user: the white-card check found the twilight's colour wrong): spectral, 48 bands
// of 10 nm over 360-830 nm (spectral.odin): the sun above the air as measured (ASTM G-173, 133,000
// lux, a little warm in sRGB), Rayleigh as λ^-4, the haze by its Ångström exponent, ozone's own
// cross-section (its Chappuis band, 500-700 nm: the twilight's blue), each band's light turned to
// linear sRGB through the CIE 1931 observer at the end (three wavelengths for r, g, b had left the
// twilight mauve). Computed once a weather over the sun's height (sky_table.odin: a table baked
// once and cached), and blended and turned to the sun's way at runtime (sky_build: ~ms).
//
// E3h, the night: the moon is a second light through the same air, its light above the air from its
// phase (the angle at the moon between the sun and the earth, α) by its magnitude, -12.73 + 0.026 α
// + 4e-9 α⁴ (Allen's; full: ~0.3 lux), a little redder than the sun's (its colour index); the
// airglow and the faint stars a glow of 2e-4 cd/m² at the zenith, brighter towards the horizon by
// the airglow layer's slant (van Rhijn, 90 km up) and dimmed by the air. The bright stars and the
// discs are drawn by the shaders (lib/light.slang's sky_seen). The key light (the one casting
// shadows): the sun when it is up, else the moon when it is up, else none.

import "core:math"
import "core:math/linalg"

Atmosphere :: struct {
	haze:          f32, // the aerosols' optical depth / 0.1 (0: 1, a clear day)
	ground_albedo: f32, // the earth below the horizon (0: 0.2)
	height:        f32, // the eye above the ground, m (0: 2)
}

// The lights over the sky (unit vectors towards them; moon false: none)
Sky_Lights :: struct {
	to_sun:  Vec3,
	to_moon: Vec3,
	moon:    bool,
}

Sky_Map :: struct {
	// sky radiance: [SKY_EL][SKY_AZ] rgb (a = 0), the azimuth φ measured from `origin` (the key light's),
	// u = 0.5 + 0.5 sign(φ) sqrt(|φ|/π) (dense round it), the elevation e as v = 0.5 + 0.5 sign(e)
	// sqrt(|e| / (π/2)) (dense round the horizon)
	texels:     [SKY_EL * SKY_AZ][4]f32,
	origin:     f32, // the map's azimuth 0 (atan2(z, x))
	sun:        Vec3, // the sun's irradiance on a surface facing it at the ground (W/m²; 0 below the horizon)
	to_sun:     Vec3,
	moon:       Vec3, // the moon's, the same way (0: none or below the horizon)
	to_moon:    Vec3,
	moon_lit:   f32, // the lit share of its disc ((1 + cos α) / 2)
	key:        Vec3, // the key light's irradiance (the sun's, else the moon's, else 0) and way
	to_key:     Vec3,
	sh:         [SH_VALUES]f32, // the sky's light as pbr_sh reads it (as sky_sh)
	sky_up:     f32, // the sky's light on level ground (W/m², luminance)
	ground_up:  f32, // the sun's and the sky's on level open ground (W/m², luminance): the exposure meter's
	ground_rgb: Vec3, // the same light in colour (W/m², linear rgb): the scene's illuminant (NME's white balance)
}

SKY_AZ :: 192
SKY_EL :: 96
MOON_SIZE :: 0.52 // degrees across, as seen
NIGHT_GLOW :: 2.0e-4 // cd/m² at the zenith: airglow and the stars too faint to draw (a dark site)

@(private = "file")
R_GROUND :: 6360e3
@(private = "file")
R_TOP :: 6460e3
@(private = "file")
MIE_G :: 0.8

@(private)
V3 :: [3]f64
@(private)
S :: [NW]f64 // a spectrum: one value a band

@(private)
ONES :: S {
	0 ..< NW = 1,
}

@(private)
exp_s :: proc(a: S) -> (r: S) {
	for v, i in a do r[i] = math.exp(v)
	return
}

// The air's coefficients a band and the bands' light to rgb, for the weather
@(private)
Spectra :: struct {
	rayleigh, mie_ext, mie_scat, ozone: S, // m^-1 at sea level (ozone: at its peak, 25 km up)
	ke:                                 [3]S, // linear sRGB (engine W/m²) a band gives per unit of the sun's light above the air
	ke_sum:                             V3,
	ke_lum:                             S, // its luminance
	sun_top:                            f64, // the sun's luminance above the air (engine W/m²)
}

// Test knobs (tools/sky_probe's ozone=, ms=; 1 in the engine): ozone's amount, the many-times
// scattered light's share. A probe that changes them must give its own cache folder
probe_ozone: f64 = 1
probe_ms: f64 = 1
probe_trans_steps := 64 // the steps along a ray to the sun (the transmittance table)
probe_ms_dirs := 64 // the many-times scattering table's directions and steps
probe_ms_steps := 20
probe_view_steps := 32 // the steps along a view ray (the sky map)

@(private)
spectra_make :: proc(haze: f64) -> (sp: Spectra) {
	M := matrix[3, 3]f64{
		3.2404542, -1.5371385, -0.4985314,
		-0.9692660, 1.8760108, 0.0415560,
		0.0556434, -0.2040259, 1.0572252,
	}
	sun, ozone, cx, cy, cz := SOLAR_IRRADIANCE, OZONE_CROSS_SECTION, CIE_X, CIE_Y, CIE_Z // indexed by a variable below
	for b in 0 ..< NW {
		lam := (LAMBDA_MIN + LAMBDA_STEP * (f64(b) + 0.5)) / 1000 // µm, the band's middle
		sp.rayleigh[b] = 1.24062e-6 / math.pow(lam, 4) // Bruneton's
		mie := haze * 0.1 / 1200 * math.pow(lam / 0.55, -1.3)
		sp.mie_ext[b] = mie
		sp.mie_scat[b] = 0.9 * mie
		sp.ozone[b] = probe_ozone * ozone[b] * 300 * 2.687e20 / 15000 // 300 Dobson units over the 15 km tent
		xyz := V3{cx[b], cy[b], cz[b]} * (683 * LAMBDA_STEP * sun[b] / f64(LUX_PER_UNIT))
		rgb := M * xyz
		for c in 0 ..< 3 {
			sp.ke[c][b] = rgb[c]
			sp.ke_sum[c] += rgb[c]
		}
		sp.ke_lum[b] = xyz.y
		sp.sun_top += xyz.y
	}
	return
}

@(private)
to_rgb :: proc(sp: ^Spectra, l: S) -> (c: V3) {
	for b in 0 ..< NW {
		c.x += sp.ke[0][b] * l[b]
		c.y += sp.ke[1][b] * l[b]
		c.z += sp.ke[2][b] * l[b]
	}
	return
}

@(private)
Air :: struct {
	rayleigh, mie: f64, // the densities at this height (the haze's in sp)
	extinct:       S,
}

@(private)
air_at :: proc(sp: ^Spectra, h: f64) -> Air {
	dr := math.exp(-h / 8000)
	dm := math.exp(-h / 1200)
	doz := max(0, 1 - abs(h - 25000) / 15000)
	return {dr, dm, sp.rayleigh * dr + sp.mie_ext * dm + sp.ozone * doz}
}

// The distance along a ray from radius r (cos mu to the vertical) to a sphere of radius R, the
// far side (-1: none)
@(private)
sphere_far :: proc(r, mu, R: f64) -> f64 {
	b := r * mu
	c := r * r - R * R
	d := b * b - c
	if d < 0 do return -1
	return -b + math.sqrt(d)
}

@(private)
sphere_near :: proc(r, mu, R: f64) -> f64 {
	b := r * mu
	c := r * r - R * R
	d := b * b - c
	if d < 0 do return -1
	t := -b - math.sqrt(d)
	return t if t > 0 else -1
}

// Transmittance to the top of the air from (r, mu): a table over height and angle
@(private)
T_H :: 64
@(private)
T_MU :: 256
@(private)
MS_H :: 32 // the many-times scattering table: heights × sun angles
@(private)
MS_MU :: 128 // 2026-12-15: 32 steps (~4° near the horizon) smeared the earth's shadow: deep twilight 2-3x too bright (-8°); 128 converged (256 within 3%)

@(private)
Tables :: struct {
	trans: [T_H * T_MU]S,
	ms:    [MS_H * MS_MU]S, // many-times scattered light per unit sun, over height × sun angle
}

@(private)
trans_compute :: proc(sp: ^Spectra, r, mu: f64) -> S {
	if sphere_near(r, mu, R_GROUND) > 0 do return {} // the ground is in the way
	L := sphere_far(r, mu, R_TOP)
	if L <= 0 do return ONES
	N := f64(probe_trans_steps)
	dt := L / N
	od: S
	for i in 0 ..< probe_trans_steps {
		t := (f64(i) + 0.5) * dt
		h := math.sqrt(r * r + t * t + 2 * r * t * mu) - R_GROUND
		od += air_at(sp, h).extinct * dt
	}
	return exp_s(-od)
}

@(private)
trans :: proc(tb: ^Tables, r, mu: f64) -> S {
	fh := clamp((r - R_GROUND) / (R_TOP - R_GROUND), 0, 1) * (T_H - 1)
	fm := clamp((mu + 1) / 2, 0, 1) * (T_MU - 1)
	h0, m0 := int(fh), int(fm)
	h1, m1 := min(h0 + 1, T_H - 1), min(m0 + 1, T_MU - 1)
	a, b := fh - f64(h0), fm - f64(m0)
	return(
		(tb.trans[h0 * T_MU + m0] * (1 - b) + tb.trans[h0 * T_MU + m1] * b) * (1 - a) +
		(tb.trans[h1 * T_MU + m0] * (1 - b) + tb.trans[h1 * T_MU + m1] * b) * a \
	)
}

@(private)
ms_at :: proc(tb: ^Tables, r, mu_s: f64) -> S {
	fh := clamp((r - R_GROUND) / (R_TOP - R_GROUND), 0, 1) * (MS_H - 1)
	fm := clamp((mu_s + 1) / 2, 0, 1) * (MS_MU - 1)
	h0, m0 := int(fh), int(fm)
	h1, m1 := min(h0 + 1, MS_H - 1), min(m0 + 1, MS_MU - 1)
	a, b := fh - f64(h0), fm - f64(m0)
	return(
		(tb.ms[h0 * MS_MU + m0] * (1 - b) + tb.ms[h0 * MS_MU + m1] * b) * (1 - a) +
		(tb.ms[h1 * MS_MU + m0] * (1 - b) + tb.ms[h1 * MS_MU + m1] * b) * a \
	)
}

@(private = "file")
phase_rayleigh :: proc(c: f64) -> f64 {return 3 / (16 * math.PI) * (1 + c * c)}

@(private = "file")
phase_mie :: proc(c: f64) -> f64 { 	// Cornette-Shanks
	g :: MIE_G
	k := 3 / (8 * math.PI) * (1 - g * g) / (2 + g * g)
	return k * (1 + c * c) / math.pow(1 + g * g - 2 * g * c, 1.5)
}

// The transmittance table's row i (sky_table's bake runs the rows on threads)
@(private)
trans_row :: proc(tb: ^Tables, sp: ^Spectra, i: int) {
	r := max(R_GROUND + (f64(i) / (T_H - 1)) * (R_TOP - R_GROUND), R_GROUND + 1)
	for j in 0 ..< T_MU do tb.trans[i * T_MU + j] = trans_compute(sp, r, f64(j) / (T_MU - 1) * 2 - 1)
}

// Hillaire's many-times scattering, row i (height) of the table: at (height, sun angle), the light
// scattered twice (isotropic) over every direction, and how much the air returns of it, summed as
// a geometric series
@(private)
ms_row :: proc(tb: ^Tables, sp: ^Spectra, albedo: f64, i: int) {
	DIRS := f64(probe_ms_dirs)
	r := max(R_GROUND + (f64(i) / (MS_H - 1)) * (R_TOP - R_GROUND), R_GROUND + 1)
	for j in 0 ..< MS_MU {
		mu_s := f64(j) / (MS_MU - 1) * 2 - 1
		sun := V3{math.sqrt(max(1 - mu_s * mu_s, 0)), mu_s, 0}
		l2, fms: S
		for k in 0 ..< probe_ms_dirs { 	// a golden spiral over the sphere
			z := 1 - (f64(k) + 0.5) / DIRS * 2
			s := math.sqrt(max(1 - z * z, 0))
			phi := f64(k) * 2.399963229728653
			d := V3{s * math.cos(phi), z, s * math.sin(phi)}
			ground := sphere_near(r, d.y, R_GROUND)
			L := ground > 0 ? ground : sphere_far(r, d.y, R_TOP)
			if L <= 0 do continue
			N := f64(probe_ms_steps)
			dt := L / N
			T := ONES
			lum, f: S
			for n in 0 ..< probe_ms_steps {
				t := (f64(n) + 0.5) * dt
				p := V3{0, r, 0} + d * t
				rr := math.sqrt(p.x * p.x + p.y * p.y + p.z * p.z)
				a := air_at(sp, rr - R_GROUND)
				scat := sp.rayleigh * a.rayleigh + sp.mie_scat * a.mie
				ts := trans(tb, rr, (p.x * sun.x + p.y * sun.y + p.z * sun.z) / rr)
				step := exp_s(-a.extinct * dt)
				integ := (ONES - step) / a.extinct
				lum += T * integ * scat * ts / (4 * math.PI)
				f += T * integ * scat / (4 * math.PI) // isotropic
				T *= step
			}
			if ground > 0 {
				up := (V3{0, r, 0} + d * ground) / R_GROUND
				c := up.x * sun.x + up.y * sun.y + up.z * sun.z
				lum += T * trans(tb, R_GROUND + 1, c) * (max(c, 0) * albedo / math.PI)
			}
			l2 += lum * (4 * math.PI / DIRS)
			fms += f * (4 * math.PI / DIRS)
		}
		l2 /= 4 * math.PI
		fms /= 4 * math.PI
		tb.ms[i * MS_MU + j] = l2 / (ONES - fms)
	}
}

// The sky-view map's direction for (v, u) (0..1 each)
sky_map_dir :: proc(origin, v, u: f32) -> Vec3 {
	s := 2 * v - 1
	e := (s * abs(s)) * math.PI / 2
	k := 2 * u - 1
	phi := math.sign(k) * k * k * math.PI
	return {
		math.cos(e) * math.cos(origin + phi),
		math.sin(e),
		math.cos(e) * math.sin(origin + phi),
	}
}

// One sun height's sky (sky_table's bake): the sun at elevation e (radians) along azimuth 0, the
// map's origin 0; out: the sky's radiance a texel (its light only: the sky's light on the ground
// below the horizon is added by sky_build), returns the sun's light at the eye (facing it)
@(private)
sun_sky :: proc(tb: ^Tables, sp: ^Spectra, e, r0, albedo: f64, out: [][3]f32) -> [3]f32 {
	to := V3{math.cos(e), math.sin(e), 0}
	for i in 0 ..< SKY_EL {
		for j in 0 ..< SKY_AZ {
			dd := sky_map_dir(0, (f32(i) + 0.5) / SKY_EL, (f32(j) + 0.5) / SKY_AZ)
			d := V3{f64(dd.x), f64(dd.y), f64(dd.z)}
			ground := sphere_near(r0, d.y, R_GROUND)
			L := ground > 0 ? ground : sphere_far(r0, d.y, R_TOP)
			c := linalg.dot(d, to)
			pr, pm := phase_rayleigh(c), phase_mie(c)
			N := f64(probe_view_steps)
			T := ONES
			lum: S
			prev := 0.0
			for n in 0 ..< probe_view_steps {
				t1 := L * math.pow((f64(n) + 1) / N, 2) // denser near the eye
				dt := t1 - prev
				t := prev + dt / 2
				prev = t1
				p := V3{0, r0, 0} + d * t
				rr := math.sqrt(p.x * p.x + p.y * p.y + p.z * p.z)
				air := air_at(sp, rr - R_GROUND)
				sr, sm := sp.rayleigh * air.rayleigh, sp.mie_scat * air.mie
				mu_s := linalg.dot(p, to) / rr
				src :=
					(sr * pr + sm * pm) * trans(tb, rr, mu_s) +
					(sr + sm) * ms_at(tb, rr, mu_s) * probe_ms
				step := exp_s(-air.extinct * dt)
				lum += T * src * (ONES - step) / air.extinct
				T *= step
			}
			if ground > 0 {
				up := (V3{0, r0, 0} + d * ground) / R_GROUND
				cs := linalg.dot(up, to)
				lum += T * trans(tb, R_GROUND + 1, cs) * (max(cs, 0) * albedo / math.PI)
			}
			v := to_rgb(sp, lum)
			out[i * SKY_AZ + j] = {f32(v.x), f32(v.y), f32(v.z)}
		}
	}
	s := to_rgb(sp, trans(tb, r0, math.sin(e)))
	return {f32(s.x), f32(s.y), f32(s.z)}
}

// What does not depend on the sun (sky_table's bake): a texel's night glow (the airglow and faint
// stars, along the airglow layer's slant, van Rhijn 90 km, through the air) and the ground's share
// below the horizon (its view path's transmittance × albedo / π: the sky's light on it, sky_build)
@(private)
sky_base :: proc(tb: ^Tables, sp: ^Spectra, r0, albedo: f64, glow_out: [][3]f32, w_out: []f32) {
	glow := V3{0.85, 1.0, 0.95} * (NIGHT_GLOW / f64(LUX_PER_UNIT))
	for i in 0 ..< SKY_EL {
		for j in 0 ..< SKY_AZ {
			dd := sky_map_dir(0, (f32(i) + 0.5) / SKY_EL, (f32(j) + 0.5) / SKY_AZ)
			d := V3{f64(dd.x), f64(dd.y), f64(dd.z)}
			ground := sphere_near(r0, d.y, R_GROUND)
			L := ground > 0 ? ground : sphere_far(r0, d.y, R_TOP)
			N :: 32
			od: S
			prev := 0.0
			for n in 0 ..< N {
				t1 := L * math.pow((f64(n) + 1) / N, 2)
				dt := t1 - prev
				t := prev + dt / 2
				prev = t1
				p := V3{0, r0, 0} + d * t
				rr := math.sqrt(p.x * p.x + p.y * p.y + p.z * p.z)
				od += air_at(sp, rr - R_GROUND).extinct * dt
			}
			T := exp_s(-od)
			k := i * SKY_AZ + j
			Tc := to_rgb(sp, T) / sp.ke_sum // the path's transmittance per channel (the sun's light weighting)
			if ground > 0 {
				tl := 0.0
				for b in 0 ..< NW do tl += sp.ke_lum[b] * T[b]
				w_out[k] = f32(tl / sp.sun_top * albedo / math.PI)
				glow_out[k] = {}
			} else {
				q := f64(R_GROUND) / (f64(R_GROUND) + 90e3)
				g := glow * Tc / math.sqrt(1 - q * q * (1 - d.y * d.y))
				glow_out[k] = {f32(g.x), f32(g.y), f32(g.z)}
				w_out[k] = 0
			}
		}
	}
}

// The moon's light above the air as a share of the sun's, at phase angle α (radians), by its
// magnitude (Allen's; ROLO's brightness agrees within 3-8%, tools/moon_colour.py)
moon_share :: proc(alpha: f32) -> f64 {
	a := f64(min(abs(alpha) * math.DEG_PER_RAD, 170))
	mag := -12.73 + 0.026 * a + 4e-9 * a * a * a * a
	return math.pow(10, -0.4 * (mag + 26.74))
}

// ROLO's lunar disk reflectance at phase angle g (degrees) a band (spectral.odin; linear between its
// bands, as rimopy; ROLO fits g 1.55-97°, beyond it extrapolated)
@(private)
moon_albedo :: proc(g_deg: f64) -> (A: S) {
	nm, a0, a1, a2, a3 := ROLO_NM, ROLO_A0, ROLO_A1, ROLO_A2, ROLO_A3
	d1, d2, d3, ap, p := ROLO_D1, ROLO_D2, ROLO_D3, ROLO_APOLLO, ROLO_P
	r: [ROLO_N]f64
	g := g_deg * math.RAD_PER_DEG
	for i in 0 ..< ROLO_N {
		ln :=
			a0[i] +
			a1[i] * g +
			a2[i] * g * g +
			a3[i] * g * g * g +
			d1[i] * math.exp(-g_deg / p[0]) +
			d2[i] * math.exp(-g_deg / p[1]) +
			d3[i] * math.cos((g_deg - p[2]) / p[3])
		r[i] = math.exp(ln) * ap[i]
	}
	for b in 0 ..< NW {
		l := LAMBDA_MIN + LAMBDA_STEP * (f64(b) + 0.5)
		j := 0
		for j < ROLO_N - 2 && nm[j + 1] < l do j += 1
		A[b] = r[j] + (r[j + 1] - r[j]) * clamp((l - nm[j]) / (nm[j + 1] - nm[j]), 0, 1)
	}
	return
}

// The moon's colour against the sun's at phase angle g (degrees), luminance 1 (2026-12-15: ROLO's
// reflectance through the sun's spectrum, was a hand-set 1.06 1.0 0.82): applied to the sun's rgb
// table (the sky's light by the moon), within 1% of the spectral product through the air
// (tools/moon_colour.py)
moon_tint :: proc(sp: ^Spectra, g_deg: f64) -> Vec3 {
	A := moon_albedo(g_deg)
	c := to_rgb(sp, A)
	lum := 0.0
	for b in 0 ..< NW do lum += sp.ke_lum[b] * A[b]
	t := c / sp.ke_sum / (lum / sp.sun_top)
	return {f32(t.x), f32(t.y), f32(t.z)}
}

// 2026-12-17 (the user: "set the values to the reference point and move on"): the sun's light from
// +6° down scaled to the measured clear-sky median on open ground (nme/data/reference/twilight_band.csv:
// USNO 171, Kishida, Sharonov, Kimball, Koomen, Spitschan; median / the model's lux), log-linear
// between; below -8° held at -8°'s. The model runs 1.2-1.9x bright there for a cause not found
// (nme/LIGHT_CURVE.md, "Ozone is the lever"). Not the moon's light, not the airglow.
TWILIGHT_FIX_DEG := [?]f64{6, 0, -2, -4, -6, -8}
TWILIGHT_FIX := [?]f64{1, 0.7412, 0.6400, 0.5269, 0.5861, 0.8188}
twilight_fix :: proc(e: f64) -> f64 {
	n := len(TWILIGHT_FIX_DEG)
	if e >= TWILIGHT_FIX_DEG[0] do return TWILIGHT_FIX[0]
	if e <= TWILIGHT_FIX_DEG[n - 1] do return TWILIGHT_FIX[n - 1]
	for i in 0 ..< n - 1 {
		a, b := TWILIGHT_FIX_DEG[i], TWILIGHT_FIX_DEG[i + 1]
		if e <= a && e >= b {
			t := (a - e) / (a - b)
			return math.exp(math.lerp(math.ln(TWILIGHT_FIX[i]), math.ln(TWILIGHT_FIX[i + 1]), t))
		}
	}
	return 1
}

// The sky for the sun and moon and the weather: the weather's table (sky_table.odin; baked once,
// cached) blended at the sun's and the moon's heights, turned to their ways (~ms, on the CPU)
sky_build :: proc(m: ^Sky_Map, lights: Sky_Lights, a: Atmosphere) {
	haze := f64(a.haze if a.haze > 0 else 1)
	albedo := f64(a.ground_albedo if a.ground_albedo > 0 else 0.2)
	height := f64(a.height if a.height > 0 else 2)
	tab := sky_table_get(haze, albedo, height)
	deg :: proc(y: f32) -> f64 {return f64(math.asin(clamp(y, -1, 1))) * math.DEG_PER_RAD}
	m.to_sun = lights.to_sun
	fix := f32(twilight_fix(deg(lights.to_sun.y)))
	m.sun = sky_table_sun(tab, deg(lights.to_sun.y)) * fix
	if lights.to_sun.y <= 0 do m.sun = {}
	m.to_moon, m.moon, m.moon_lit = lights.to_moon, {}, 0
	moon_scale: Vec3
	if lights.moon {
		cos_a := -linalg.dot(lights.to_moon, lights.to_sun)
		m.moon_lit = (1 + cos_a) / 2
		alpha := math.acos(clamp(cos_a, -1, 1))
		moon_scale = moon_tint(&tab.sp, f64(alpha) * math.DEG_PER_RAD) * f32(moon_share(alpha)) // the sun's sky × the moon's share of its light, its colour
		if lights.to_moon.y > 0 do m.moon = sky_table_sun(tab, deg(lights.to_moon.y)) * moon_scale
	}
	m.key, m.to_key = {}, lights.to_sun
	if lights.to_sun.y > 0 do m.key = m.sun
	else if lights.moon && lights.to_moon.y > 0 do m.key, m.to_key = m.moon, lights.to_moon
	m.origin = math.atan2(m.to_key.z, m.to_key.x)
	sun_on := lights.to_sun.y > -0.35 // the sun lights the air until ~20° under the horizon
	moon_on := lights.moon && lights.to_moon.y > -0.05 && lights.to_sun.y < 0.05 // by day its light is lost in the sun's
	sun_map, moon_map: [][3]f32
	if sun_on do sun_map = sky_table_map(tab, deg(lights.to_sun.y))
	if moon_on do moon_map = sky_table_map(tab, deg(lights.to_moon.y))
	defer delete(sun_map)
	defer delete(moon_map)
	o_sun := math.atan2(lights.to_sun.z, lights.to_sun.x)
	o_moon := math.atan2(lights.to_moon.z, lights.to_moon.x)
	for i in 0 ..< SKY_EL {
		for j in 0 ..< SKY_AZ {
			k := i * SKY_AZ + j
			c := Vec3(tab.glow[k])
			d := sky_map_dir(m.origin, (f32(i) + 0.5) / SKY_EL, (f32(j) + 0.5) / SKY_AZ)
			if sun_on do c += (o_sun == m.origin ? Vec3(sun_map[k]) : map_sample(sun_map, o_sun, d)) * fix
			if moon_on do c += (o_moon == m.origin ? Vec3(moon_map[k]) : map_sample(moon_map, o_moon, d)) * moon_scale
			m.texels[k] = {c.x, c.y, c.z, tab.w[k]}
		}
	}
	lum3 :: Vec3{0.2126, 0.7152, 0.0722}
	up: Vec3
	N :: 64
	dw := f32(math.PI / 2 / N * (math.PI / N))
	for i in 0 ..< N {
		th := (f32(i) + 0.5) / N * math.PI / 2
		st, ct := math.sin(th), math.cos(th)
		for j in 0 ..< 2 * N {
			ph := (f32(j) + 0.5) / (2 * N) * 2 * math.PI
			up += sky_map_radiance(m, {st * math.cos(ph), ct, st * math.sin(ph)}) * (ct * st * dw)
		}
	}
	m.sky_up = up.x * lum3.x + up.y * lum3.y + up.z * lum3.z
	for &t in m.texels { 	// the ground below the horizon, lit by the sky too (and by the key light: in the march)
		t.xyz += up * t.w
		t.w = 0
	}
	// the ambient light (as sky_sh: the radiance on 9 spherical harmonics, cosine-convolved, over π)
	m.sh = sky_sh_from(m)
	m.ground_up = m.sky_up + luminance(m.key) * max(m.to_key.y, 0)
	m.ground_rgb = up + m.key * max(m.to_key.y, 0)
}

// A table map's radiance towards unit d, its azimuth 0 at origin (bilinear, as sky_map_radiance)
@(private)
map_sample :: proc(t: [][3]f32, origin: f32, d: Vec3) -> Vec3 {
	e := math.asin(clamp(d.y, -1, 1))
	s := e / (math.PI / 2)
	v := 0.5 + 0.5 * math.sign(s) * math.sqrt(abs(s))
	phi := math.mod(math.atan2(d.z, d.x) - origin + 3 * math.PI, 2 * math.PI) - math.PI
	u := 0.5 + 0.5 * math.sign(phi) * math.sqrt(abs(phi) / math.PI)
	fx := clamp(u * SKY_AZ - 0.5, 0, SKY_AZ - 1)
	fy := clamp(v * SKY_EL - 0.5, 0, SKY_EL - 1)
	x0, y0 := int(fx), int(fy)
	x1, y1 := min(x0 + 1, SKY_AZ - 1), min(y0 + 1, SKY_EL - 1)
	a, b := fx - f32(x0), fy - f32(y0)
	at :: proc(t: [][3]f32, x, y: int) -> Vec3 {return Vec3(t[y * SKY_AZ + x])}
	return(
		(at(t, x0, y0) * (1 - a) + at(t, x1, y0) * a) * (1 - b) +
		(at(t, x0, y1) * (1 - a) + at(t, x1, y1) * a) * b \
	)
}

// The map's radiance towards unit d (bilinear; as lib/sky.slang's sky_light)
sky_map_radiance :: proc(m: ^Sky_Map, d: Vec3) -> Vec3 {
	e := math.asin(clamp(d.y, -1, 1))
	s := e / (math.PI / 2)
	v := 0.5 + 0.5 * math.sign(s) * math.sqrt(abs(s))
	phi := math.mod(math.atan2(d.z, d.x) - m.origin + 3 * math.PI, 2 * math.PI) - math.PI
	u := 0.5 + 0.5 * math.sign(phi) * math.sqrt(abs(phi) / math.PI)
	fx := clamp(u * SKY_AZ - 0.5, 0, SKY_AZ - 1)
	fy := clamp(v * SKY_EL - 0.5, 0, SKY_EL - 1)
	x0, y0 := int(fx), int(fy)
	x1, y1 := min(x0 + 1, SKY_AZ - 1), min(y0 + 1, SKY_EL - 1)
	a, b := fx - f32(x0), fy - f32(y0)
	t :: proc(m: ^Sky_Map, x, y: int) -> Vec3 {return m.texels[y * SKY_AZ + x].xyz}
	return(
		(t(m, x0, y0) * (1 - a) + t(m, x1, y0) * a) * (1 - b) +
		(t(m, x0, y1) * (1 - a) + t(m, x1, y1) * a) * b \
	)
}

// (public 2026-12-16: NME's night light, world.odin, reshapes the map and takes its SH again)
sky_sh_from :: proc(m: ^Sky_Map) -> [SH_VALUES]f32 {
	N_THETA :: 128
	N_PHI :: 256
	acc: [9]Vec3
	for i in 0 ..< N_THETA {
		theta := (f32(i) + 0.5) / N_THETA * math.PI
		st, ct := math.sin(theta), math.cos(theta)
		dw := st * (math.PI / N_THETA) * (2 * math.PI / N_PHI)
		for j in 0 ..< N_PHI {
			phi := (f32(j) + 0.5) / N_PHI * 2 * math.PI
			d := Vec3{st * math.cos(phi), ct, st * math.sin(phi)}
			l := sky_map_radiance(m, d) * dw
			x, y, z := d.x, d.y, d.z
			basis := [9]f32 {
				0.282095,
				0.488603 * y,
				0.488603 * z,
				0.488603 * x,
				1.092548 * x * y,
				1.092548 * y * z,
				0.315392 * (3 * z * z - 1),
				1.092548 * x * z,
				0.546274 * (x * x - y * y),
			}
			for bv, n in basis do acc[n] += l * bv
		}
	}
	band := [9]f32{1, 2.0 / 3, 2.0 / 3, 2.0 / 3, 0.25, 0.25, 0.25, 0.25, 0.25}
	out: [SH_VALUES]f32
	for n in 0 ..< 9 {
		c := acc[n] * band[n]
		out[4 * n], out[4 * n + 1], out[4 * n + 2] = c.x, c.y, c.z
	}
	return out
}

// Luminance of linear rgb (Rec. 709)
luminance :: proc(c: Vec3) -> f32 {return 0.2126 * c.x + 0.7152 * c.y + 0.0722 * c.z}
