// Music Visualizer (2.8.1) – Metal-Shader der fünf Themes.
//
// Aufbau je Bild (VisualizerRenderer):
//   1. Theme-Shader → Feedback-Textur (rgba16Float). Jedes Theme liest dabei das vorige Bild (verzerrt, gedreht,
//      gezoomt und abklingend) und zeichnet neue Formen darüber – so entstehen Lichtspuren, Tunnel, Schlieren und
//      Farbsäume, die sich mit der Musik ständig verändern (die Idee früherer Visualisierungen, ohne ihr Aussehen).
//   2. Present-Shader → Bildschirm: weiche Lichterkurve, Einblenden, Rauschen gegen Farbstufen.
//
// Die App wird mit `swift build` gebaut (ohne Metal-Übersetzung im Build), deshalb übersetzt der Renderer diesen
// Quelltext einmal zur Laufzeit. Keine Geometrie, keine Texturen außer dem Feedback, keine Speicheranforderungen
// je Bild. Koordinaten: `uv` 0…1 (y nach oben), `px` in Pixeln.
//
// Szenen: `u.d.w` steigt bei einem Drop oder nach ≈ 32 s Musik um 1 (gleitend). Jedes Theme hat zwei Anordnungen
// und wechselt dabei Anordnung, Farben, Dreh- und Zoomrichtung.

public enum VisualizerShaderSource {
    /// Fragment-Funktion je Theme (Index = `VisualizerTheme.shaderIndex`).
    public static let functionNames = ["vis_spectrum_glass", "vis_liquid_waves", "vis_neon_pulse", "vis_orbital_sound", "vis_prism_dimension"]
    public static let vertexFunction = "vis_vertex"
    public static let presentFunction = "vis_present"

    public static let source = #"""
#include <metal_stdlib>
using namespace metal;

struct VisUniforms {
    float4 a;        // Breite, Höhe, Zeit, dunkel
    float4 b;        // Bass, Mitten, Höhen, Pegel (weich)
    float4 c;        // Impuls, Fluss, Energie, Bewegung
    float4 tint;     // Akzent rgb, Einblenden
    float4 d;        // Bass, Mitten, Höhen (schnell), Szene
    float4 e;        // langsame Energie, Sekunden seit Impuls, Impulszähler, Bildzähler
    float4 bands[12];
    float4 peaks[12];
};

struct VSOut {
    float4 position [[position]];
    float2 uv;
};

constexpr sampler fbSampler(coord::normalized, address::clamp_to_edge, filter::linear);

vertex VSOut vis_vertex(uint vid [[vertex_id]]) {
    float2 p = float2(float((vid << 1) & 2), float(vid & 2));
    VSOut o;
    o.position = float4(p * 2.0 - 1.0, 0.0, 1.0);
    o.uv = p;
    return o;
}

// ================================================================ Hilfen

static float band(constant VisUniforms& u, int i) {
    int k = clamp(i, 0, 47);
    return u.bands[k >> 2][k & 3];
}

static float peakOf(constant VisUniforms& u, int i) {
    int k = clamp(i, 0, 47);
    return u.peaks[k >> 2][k & 3];
}

/// Band an einer stetigen Stelle 0…1 (weich zwischen den Bändern).
static float bandAt(constant VisUniforms& u, float x) {
    float f = clamp(x, 0.0, 1.0) * 47.0;
    int i = int(floor(f));
    float t = f - float(i);
    t = t * t * (3.0 - 2.0 * t);
    return mix(band(u, i), band(u, i + 1), t);
}

static float hash11(float p) {
    return fract(sin(p * 127.1 + 11.3) * 43758.5453);
}

static float hash21(float2 p) {
    p = fract(p * float2(123.34, 456.21));
    p += dot(p, p + 45.32);
    return fract(p.x * p.y);
}

static float vnoise(float2 p) {
    float2 i = floor(p);
    float2 f = fract(p);
    float2 w = f * f * (3.0 - 2.0 * f);
    float a = hash21(i);
    float b = hash21(i + float2(1.0, 0.0));
    float c = hash21(i + float2(0.0, 1.0));
    float d = hash21(i + float2(1.0, 1.0));
    return mix(mix(a, b, w.x), mix(c, d, w.x), w.y);
}

static float fbm(float2 p, int octaves) {
    float v = 0.0;
    float amp = 0.5;
    for (int k = 0; k < octaves; k++) {
        v += amp * vnoise(p);
        p = p * 2.03 + float2(1.7, 9.2);
        amp *= 0.5;
    }
    return v;
}

static float2x2 rot2(float a) {
    float c = cos(a), s = sin(a);
    return float2x2(float2(c, s), float2(-s, c));
}

static float3x3 rotX(float a) { float c = cos(a), s = sin(a); return float3x3(float3(1.0, 0.0, 0.0), float3(0.0, c, s), float3(0.0, -s, c)); }
static float3x3 rotY(float a) { float c = cos(a), s = sin(a); return float3x3(float3(c, 0.0, -s), float3(0.0, 1.0, 0.0), float3(s, 0.0, c)); }
static float3x3 rotZ(float a) { float c = cos(a), s = sin(a); return float3x3(float3(c, s, 0.0), float3(-s, c, 0.0), float3(0.0, 0.0, 1.0)); }

static float sdRoundBox(float2 p, float2 b, float r) {
    float2 q = abs(p) - b + r;
    return length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - r;
}

static float sdSegment(float2 p, float2 a, float2 b) {
    float2 pa = p - a, ba = b - a;
    float h = clamp(dot(pa, ba) / max(dot(ba, ba), 1e-6), 0.0, 1.0);
    return length(pa - ba * h);
}

/// Kosinus-Palette (weiche, satte Verläufe).
static float3 cosPalette(float t, float3 a, float3 b, float3 c, float3 d) {
    return a + b * cos(6.2831853 * (c * t + d));
}

/// Spektralfarben (Prisma).
static float3 spectral(float t) {
    return saturate(cosPalette(t, float3(0.5), float3(0.5), float3(1.0), float3(0.0, 0.33, 0.67)));
}

/// Voriges Bild an `uv` (y nach oben).
static float3 fbAt(texture2d<float> prev, float2 uv) {
    return prev.sample(fbSampler, float2(uv.x, 1.0 - uv.y)).rgb;
}

/// Leuchtlinie: heller Kern, weicher Schein.
static float glowLine(float d, float w) {
    return smoothstep(w, 0.0, d) + exp(-d / (w * 4.0)) * 0.35 + exp(-d / (w * 14.0)) * 0.12;
}

/// Szenen: aktuelle und nächste Anordnung, Übergang, Zufallswerte je Szene.
struct SceneMix {
    int i0;
    int i1;
    float t;
    float seed0;
    float seed1;
};

static SceneMix sceneMix(float scene, int count) {
    SceneMix m;
    float f = floor(scene);
    m.i0 = int(f) % count;
    m.i1 = (int(f) + 1) % count;
    m.t = smoothstep(0.08, 0.92, scene - f);
    m.seed0 = hash11(f * 1.618 + 0.37);
    m.seed1 = hash11((f + 1.0) * 1.618 + 0.37);
    return m;
}

static float3 accent(constant VisUniforms& u) { return u.tint.rgb; }

// ================================================================ Bildschirm

fragment float4 vis_present(VSOut in [[stage_in]], constant VisUniforms& u [[buffer(0)]], texture2d<float> src [[texture(0)]]) {
    float3 col = max(src.sample(fbSampler, float2(in.uv.x, 1.0 - in.uv.y)).rgb, 0.0);
    // Weiche Schulter über 0,8: Lichter brennen nicht hart aus
    float3 over = max(col - 0.8, 0.0);
    col = min(col, 0.8) + 0.2 * (1.0 - exp(-over / 0.2));
    float dark = u.a.w;
    float3 ground = mix(float3(0.955, 0.95, 0.975), float3(0.0), dark);
    col = mix(ground, col, saturate(u.tint.w));
    float2 px = in.uv * u.a.xy;
    col += (hash21(px + fract(u.a.z) * 17.0) - 0.5) / 255.0;
    return float4(saturate(col), 1.0);
}

// ================================================================ 1 · Spectrum Glass
// Glasbalken in mehreren Ebenen. Anordnung A: drei Reihen auf einem Glasboden in Perspektive (vorn weich, Mitte
// gespiegelt und gemischt, hinten die langsam fallenden Spitzen), dazu von oben hängende Lichtfäden (Höhen) und
// aufsteigende Lichtspuren. Anordnung B: ein Glasring, außen das Spektrum, innen die Spitzen gegenläufig,
// mit nach außen fließenden Spuren.

static float3 glassColor(float x, constant VisUniforms& u, float seed) {
    float h = fract(x * 0.85 + seed);
    float3 c0 = mix(float3(0.98, 0.43, 0.62), accent(u), 0.4);
    float3 c1 = float3(0.58, 0.46, 1.00);
    float3 c2 = float3(0.30, 0.80, 1.00);
    float3 c3 = float3(0.40, 0.95, 0.78);
    if (h < 0.25) { return mix(c0, c1, h * 4.0); }
    if (h < 0.5) { return mix(c1, c2, (h - 0.25) * 4.0); }
    if (h < 0.75) { return mix(c2, c3, (h - 0.5) * 4.0); }
    return mix(c3, c0, (h - 0.75) * 4.0);
}

static void glassBar(thread float3& acc, thread float& accA, float2 p, float2 center, float hw, float hh,
                     float3 bc, float dark, float high, float alphaScale) {
    float d = sdRoundBox(p - center, float2(hw, hh), hw);
    float inside = saturate(0.5 - d);
    if (inside <= 0.0) { return; }
    float t = saturate((p.y - (center.y - hh)) / max(2.0 * hh, 1.0));
    float rim = saturate(1.0 - abs(d + 1.0) / 1.2);
    float spec = smoothstep(hw * 0.55, 0.0, abs(p.x - (center.x - hw * 0.35))) * (0.25 + 0.45 * high);
    float3 fill = mix(bc * mix(0.80, 0.62, dark), mix(bc, float3(1.0), mix(0.22, 0.55, dark)), t);
    float3 c = fill + spec * mix(0.55, 1.0, dark) + rim * 0.55 * dark;
    c = mix(c, bc * 0.5, rim * (1.0 - dark) * 0.55);
    float a = inside * (mix(0.76, 0.62, dark) + rim * 0.30) * alphaScale;
    acc = acc * (1.0 - a) + c * a;
    accA = accA + a * (1.0 - accA);
}

static void spectrumFloor(constant VisUniforms& u, float2 px, float2 res, float dark, float seed,
                          thread float3& acc, thread float& accA, thread float3& glow) {
    float W = res.x, H = res.y;
    float high = u.d.z;
    float horizon = H * 0.50;
    for (int k = 2; k >= 0; k--) {
        float s = 1.0 / (1.0 + 0.8 * float(k));
        float base = horizon - (horizon - H * 0.15) * s;
        float span = W * 0.90 * s;
        float left = W * 0.5 - span * 0.5 + (float(k) - 1.0) * W * 0.04 * sin(u.c.y * 0.13 + seed * 6.0);
        float sw = span / 48.0;
        float bw = sw * 0.64;
        float maxH = H * 0.46 * s;
        float alphaScale = mix(1.0, 0.5, float(k) * 0.5);
        int i0 = int(floor((px.x - left) / sw));
        for (int j = -1; j <= 1; j++) {
            int i = i0 + j;
            if (i < 0 || i > 47) { continue; }
            int bi = (k == 1) ? 47 - i : i;
            float v = k == 0 ? band(u, bi) : (k == 1 ? mix(band(u, bi), u.d.y * 0.9, 0.35) : peakOf(u, bi));
            float h = max(bw, maxH * (0.04 + 0.96 * v));
            float cx = left + (float(i) + 0.5) * sw;
            float3 bc = glassColor(float(bi) / 47.0 + float(k) * 0.11, u, seed);
            if (px.y >= base - 1.0) {
                glassBar(acc, accA, px, float2(cx, base + h * 0.5), bw * 0.5, h * 0.5, bc, dark, high, alphaScale);
            } else {
                // Spiegelung im Glasboden
                float my = base + (base - px.y) * 1.7;
                float fade = 0.30 * saturate(1.0 - (base - px.y) / (H * 0.12 * s + 1.0));
                glassBar(acc, accA, float2(px.x, my), float2(cx, base + h * 0.5), bw * 0.5, h * 0.5, bc, dark, high, alphaScale * fade);
            }
            float dx = abs(px.x - cx);
            glow += bc * exp(-dx / (bw * 1.6)) * step(base, px.y) * smoothstep(base + h + bw * 4.0, base + h * 0.5, px.y) * v * 0.05 * alphaScale;
        }
    }
    // Von oben hängende Lichtfäden mit Tropfen (Höhen, schnell)
    float sw2 = W / 72.0;
    float fi = floor(px.x / sw2);
    float x01 = (fi + 0.5) / 72.0;
    float hv = bandAt(u, 0.40 + 0.60 * fract(x01 * 1.7 + seed)) * (0.25 + 1.1 * u.d.z);
    float len = H * 0.34 * hv;
    float cxs = (fi + 0.5) * sw2;
    float dx2 = abs(px.x - cxs);
    float tip = H - len;
    float strand = smoothstep(1.3, 0.2, dx2) * step(tip, px.y) * (0.25 + 0.75 * (px.y - tip) / max(len, 1.0)) * 0.35;
    float drop = exp(-length(float2(dx2, px.y - tip)) / 2.6) * 0.9;
    float3 sc = glassColor(x01 + 0.5, u, seed);
    glow += mix(sc * 0.6, sc, dark) * (strand + drop) * smoothstep(0.02, 0.15, hv);
}

static void spectrumRadial(constant VisUniforms& u, float2 px, float2 res, float dark, float seed,
                           thread float3& acc, thread float& accA, thread float3& glow) {
    float m = min(res.x, res.y);
    float2 p = px - res * 0.5;
    float dir = seed > 0.5 ? 1.0 : -1.0;
    float high = u.d.z;
    for (int ring = 0; ring < 2; ring++) {
        float spin = u.c.y * (0.07 + 0.05 * seed) * (ring == 0 ? dir : -dir);
        float2 q = rot2(spin) * p;
        float r = length(q);
        float ang = atan2(q.y, q.x);
        float slots = ring == 0 ? 96.0 : 64.0;
        float a01 = (ang + M_PI_F) / (2.0 * M_PI_F);
        float slot = floor(a01 * slots);
        float local = fract(a01 * slots) - 0.5;
        int bi = int(abs(slot - slots * 0.5) / (slots * 0.5) * 47.0);
        float r0 = m * (0.20 + 0.025 * u.d.x);
        float3 bc = glassColor(float(bi) / 47.0 + float(ring) * 0.3, u, seed);
        if (ring == 0) {
            float v = band(u, bi);
            float len = m * (0.025 + 0.27 * v);
            float hw = M_PI_F * r / slots * 0.62;
            float2 bp = float2(local * 2.0 * M_PI_F * r / slots, r - (r0 + len * 0.5 + 4.0));
            glassBar(acc, accA, bp + float2(0.0, len * 0.5), float2(0.0, len * 0.5), max(hw, 1.0), len * 0.5, bc, dark, high, 1.0);
            glow += bc * exp(-abs(r - r0 - len) / 6.0) * exp(-abs(bp.x) / (hw * 2.0 + 1.0)) * v * 0.10;
        } else {
            float v = peakOf(u, bi);
            float len = m * (0.02 + 0.10 * v);
            float hw = M_PI_F * r / slots * 0.55;
            float2 bp = float2(local * 2.0 * M_PI_F * r / slots, (r0 - 6.0) - r);
            glassBar(acc, accA, bp, float2(0.0, len * 0.5), max(hw, 0.8), len * 0.5, bc, dark, high, 0.7);
        }
    }
    // Glasring
    float r = length(p);
    float r0 = m * (0.20 + 0.025 * u.d.x);
    float ringLine = exp(-abs(r - r0) / 1.6);
    glow += mix(float3(1.0), accent(u), 0.3) * ringLine * (0.35 + 0.65 * u.c.x) * mix(0.6, 1.0, dark);
    // Kern: weiche Glaslinse
    glow += mix(float3(0.6, 0.55, 1.0), accent(u), 0.4) * exp(-r / (r0 * 0.5)) * 0.10 * (0.4 + u.b.x);
}

fragment float4 vis_spectrum_glass(VSOut in [[stage_in]], constant VisUniforms& u [[buffer(0)]], texture2d<float> prev [[texture(0)]]) {
    float2 res = u.a.xy;
    float2 uv = in.uv;
    float2 px = uv * res;
    float dark = u.a.w;
    float aspect = res.x / res.y;
    SceneMix sm = sceneMix(u.d.w, 2);

    // Hintergrund
    float3 bg = mix(mix(float3(0.89, 0.88, 0.96), float3(0.975, 0.97, 0.99), uv.y),
                    mix(float3(0.010, 0.010, 0.028), float3(0.050, 0.045, 0.095), uv.y), dark);
    float2 gd = (uv - float2(0.5, 0.36)) * float2(aspect, 1.5);
    bg += mix(accent(u), float3(0.55, 0.45, 1.0), 0.35) * exp(-dot(gd, gd) * 2.4) * (0.05 + 0.16 * u.b.x) * mix(0.7, 1.2, dark);

    // Feedback: A – Spuren steigen auf und ziehen zur Mitte; B – fließen aus dem Ring nach außen und drehen
    float2 c0 = uv - 0.5;
    float2 wA = float2(c0.x * (0.997 - 0.004 * u.d.x), c0.y - 0.0035 - 0.006 * u.d.x) + 0.5;
    float2 cb = float2(c0.x * aspect, c0.y);
    cb = rot2(0.004 * (sm.seed0 > 0.5 ? 1.0 : -1.0)) * cb * (0.982 - 0.02 * u.c.x);
    float2 wB = float2(cb.x / aspect, cb.y) + 0.5;
    float2 w0 = sm.i0 == 0 ? wA : wB;
    float2 w1 = sm.i1 == 0 ? wA : wB;
    float3 trail = mix(fbAt(prev, w0), fbAt(prev, w1), sm.t);
    float keep = mix(0.74, 0.86, dark) + 0.06 * u.c.z;
    float3 col = mix(bg, trail, keep);

    float3 acc = float3(0.0);
    float accA = 0.0;
    float3 glow = float3(0.0);
    float3 acc1 = float3(0.0);
    float accA1 = 0.0;
    float3 glow1 = float3(0.0);
    if (sm.i0 == 0) { spectrumFloor(u, px, res, dark, sm.seed0, acc, accA, glow); }
    else { spectrumRadial(u, px, res, dark, sm.seed0, acc, accA, glow); }
    if (sm.t > 0.001) {
        if (sm.i1 == 0) { spectrumFloor(u, px, res, dark, sm.seed1, acc1, accA1, glow1); }
        else { spectrumRadial(u, px, res, dark, sm.seed1, acc1, accA1, glow1); }
        acc = mix(acc, acc1, sm.t);
        accA = mix(accA, accA1, sm.t);
        glow = mix(glow, glow1, sm.t);
    }
    col = col * (1.0 - accA) + acc;
    col += glow * mix(0.55, 1.0, dark);
    // Wandernder Lichtschein über das Glas
    float sweep = smoothstep(0.08, 0.0, abs(fract(uv.x * 0.5 - uv.y * 0.2 - u.c.y * 0.04) - 0.5));
    col += sweep * accA * 0.10;
    return float4(col, 1.0);
}

// ================================================================ 2 · Liquid Waves
// Anordnung A: ein Meer aus Licht in Perspektive – Dünung aus mehreren Richtungen (Mitten), Kräuseln (Höhen),
// Ringwellen von jedem Bass-Impuls, das Spektrum als Form der Oberfläche; Höhenlinien zeigen die Tiefe, ein
// wanderndes Licht spiegelt sich. Anordnung B: Blick von oben auf eine Wasserfläche, auf der vier Quellen Wellen
// aussenden, die sich überlagern und auslöschen – leuchtende Interferenz mit fließenden Spuren.

static float oceanHeight(float2 w, constant VisUniforms& u, float seed) {
    float t = u.c.y * 1.4;
    float mid = u.b.y, high = u.d.z;
    float h = 0.0;
    h += 0.22 * (0.35 + mid) * sin(dot(w, float2(0.80, 0.60)) * 1.05 - t * 1.6 + seed * 3.0);
    h += 0.16 * (0.35 + mid) * sin(dot(w, float2(-0.55, 0.84)) * 1.65 - t * 2.1 + seed * 6.0);
    h += 0.10 * (0.30 + u.b.x) * sin(dot(w, float2(0.10, 1.0)) * 0.55 - t * 0.9);
    h += 0.045 * (0.25 + 1.3 * high) * sin(dot(w, float2(0.25, 0.97)) * 6.5 - t * 5.0) * sin(w.x * 4.1 + t * 3.1);
    // Ringwelle vom letzten Bass-Impuls
    float age = u.e.y;
    float2 src = float2((hash11(u.e.z) - 0.5) * 7.0, 5.0 + hash11(u.e.z + 7.0) * 7.0);
    float dd = length(w - src);
    float rr = age * 6.0;
    h += 0.75 * (0.3 + u.d.x) * exp(-age * 1.1) * exp(-(dd - rr) * (dd - rr) * 0.7) * sin((dd - rr) * 5.0);
    // Spektrum als Form quer über die Fläche
    h += 0.40 * bandAt(u, saturate(w.x / 14.0 + 0.5)) * exp(-abs(w.y - 7.0) * 0.12);
    return h;
}

static float3 waveSky(float2 uv, float dark, float3 lightCol, float2 sun, float aspect) {
    float3 sky = mix(mix(float3(0.80, 0.88, 0.97), float3(0.97, 0.96, 0.99), uv.y),
                     mix(float3(0.02, 0.04, 0.10), float3(0.0, 0.0, 0.02), uv.y), dark);
    float2 d = (uv - sun) * float2(aspect, 1.0);
    sky += lightCol * (exp(-length(d) * 9.0) * 0.8 + exp(-length(d) * 2.5) * 0.25) * mix(0.6, 1.0, dark);
    return sky;
}

static float3 liquidOcean(constant VisUniforms& u, float2 uv, float2 res, float dark, float seed) {
    float aspect = res.x / res.y;
    float hz = 0.60 + 0.03 * sin(u.c.y * 0.11);
    float3 lightCol = mix(cosPalette(seed, float3(0.6), float3(0.4), float3(1.0), float3(0.0, 0.25, 0.5)), accent(u), 0.25);
    float2 sun = float2(0.5 + 0.25 * sin(u.c.y * 0.07 + seed * 6.0), hz + 0.12);
    float3 sky = waveSky(uv, dark, lightCol, sun, aspect);
    if (uv.y >= hz) {
        return sky;
    }
    float camH = 2.4, focal = 1.6;
    float sx = (uv.x - 0.5) * aspect;
    float dy = max(hz - uv.y, 0.0015);
    float z = camH * focal / dy;
    float2 w = float2(sx * z / focal, z);
    float h = 0.0;
    for (int it = 0; it < 2; it++) {
        h = oceanHeight(w, u, seed);
        z = max((camH - h) * focal / dy, 0.3);
        w = float2(sx * z / focal, z);
    }
    float e = 0.06 + z * 0.01;
    float hx = oceanHeight(w + float2(e, 0.0), u, seed) - oceanHeight(w - float2(e, 0.0), u, seed);
    float hzz = oceanHeight(w + float2(0.0, e), u, seed) - oceanHeight(w - float2(0.0, e), u, seed);
    float3 n = normalize(float3(-hx / (2.0 * e), 1.0, -hzz / (2.0 * e)));
    float3 v = normalize(float3(sx, -(camH - h) / z * focal, focal));
    float3 rdir = reflect(v, n);
    float fres = pow(1.0 - saturate(dot(n, -v)), 4.0) * 0.85 + 0.15;
    float3 ldir = normalize(float3((sun.x - 0.5) * aspect, 0.35, 1.0));
    float spec = pow(saturate(dot(rdir, ldir)), 80.0) * (1.0 + 2.0 * u.d.z);
    float3 deep = mix(float3(0.12, 0.35, 0.65), float3(0.01, 0.05, 0.14), dark);
    float3 col = mix(deep, sky * 0.9 + lightCol * 0.1, fres);
    col += lightCol * spec * 1.6;
    // Höhenlinien: leuchtende Konturen zeigen die Form der Klangwelt
    float iso = abs(fract(h * 5.0 + u.c.y * 0.1) - 0.5);
    float lines = smoothstep(0.08, 0.0, iso) * (0.25 + 0.75 * u.b.y);
    float3 lineCol = mix(lightCol, float3(0.4, 0.9, 1.0), 0.5);
    col += lineCol * lines * exp(-z * 0.06) * mix(0.35, 0.9, dark);
    // Kämme leuchten bei Bass
    col += lightCol * smoothstep(0.35, 0.8, h) * (0.2 + 0.8 * u.d.x) * 0.5;
    // Dunst zum Horizont
    float fog = 1.0 - exp(-z * 0.035);
    col = mix(col, sky, fog);
    return col;
}

static float3 liquidPond(constant VisUniforms& u, float2 uv, float2 res, float dark, float seed) {
    float aspect = res.x / res.y;
    float2 p = (uv - 0.5) * float2(aspect, 1.0) * 6.0;
    float t = u.c.y * 1.6;
    float field = 0.0;
    float2 grad = float2(0.0);
    for (int k = 0; k < 4; k++) {
        float fk = float(k);
        float2 src = float2(sin(t * (0.21 + 0.07 * fk) + fk * 1.9 + seed * 6.0) * 2.6 * aspect,
                            cos(t * (0.17 + 0.05 * fk) + fk * 2.7) * 2.2);
        float amp = k == 0 ? u.b.x : (k == 1 ? u.b.y : (k == 2 ? u.d.z : u.b.w));
        float freq = 2.2 + fk * 0.9 + 1.2 * amp;
        float2 dv = p - src;
        float dd = length(dv) + 1e-3;
        float s = sin(dd * freq - t * (3.0 + fk));
        float c = cos(dd * freq - t * (3.0 + fk));
        float att = (0.4 + amp) / sqrt(dd + 0.6);
        field += s * att;
        grad += (dv / dd) * c * freq * att;
    }
    // Ringwelle vom letzten Impuls aus der Mitte
    float age = u.e.y;
    float rp = length(p) - age * 5.0;
    field += 1.6 * u.d.x * exp(-age * 1.4) * exp(-rp * rp * 1.2) * sin(rp * 7.0);
    // Kaustik: Licht sammelt sich, wo sich die Wellen bündeln
    float caustic = pow(saturate(1.0 - length(grad) * 0.08), 6.0) * 0.6 + smoothstep(0.6, 1.6, field) * 0.6;
    float3 pal = cosPalette(field * 0.12 + seed + u.c.y * 0.02, float3(0.45, 0.5, 0.6), float3(0.4, 0.35, 0.4), float3(1.0, 1.0, 1.0), float3(0.0, 0.15, 0.3));
    float3 water = mix(mix(float3(0.75, 0.88, 0.97), float3(0.55, 0.75, 0.92), 0.5 + 0.5 * sin(field)), float3(0.0, 0.03, 0.08), dark);
    float3 col = water + pal * caustic * mix(0.5, 1.0, dark);
    col += float3(1.0) * smoothstep(1.3, 2.2, field) * 0.25 * (0.3 + u.d.z);
    return col;
}

fragment float4 vis_liquid_waves(VSOut in [[stage_in]], constant VisUniforms& u [[buffer(0)]], texture2d<float> prev [[texture(0)]]) {
    float2 res = u.a.xy;
    float2 uv = in.uv;
    float dark = u.a.w;
    float aspect = res.x / res.y;
    SceneMix sm = sceneMix(u.d.w, 2);

    float3 a = sm.i0 == 0 ? liquidOcean(u, uv, res, dark, sm.seed0) : liquidPond(u, uv, res, dark, sm.seed0);
    if (sm.t > 0.001) {
        float3 b = sm.i1 == 0 ? liquidOcean(u, uv, res, dark, sm.seed1) : liquidPond(u, uv, res, dark, sm.seed1);
        a = mix(a, b, sm.t);
    }
    // Feedback: das Meer verwischt leicht (Bewegungsunschärfe), die Teichfläche wirbelt sichtbar
    float2 c0 = (uv - 0.5) * float2(aspect, 1.0);
    float swirl = 0.010 * sin(length(c0) * 6.0 - u.c.y);
    float2 wP = float2((rot2(swirl) * c0 * 0.996).x / aspect, (rot2(swirl) * c0 * 0.996).y) + 0.5;
    float pondW = sm.i0 == 1 ? 1.0 - sm.t : sm.t;
    float2 wpos = mix(uv, wP, pondW);
    float3 trail = fbAt(prev, wpos);
    float keep = mix(0.30, 0.72, pondW) * mix(0.85, 1.0, dark);
    float3 col = mix(a, max(a, trail), keep);
    return float4(col, 1.0);
}

// ================================================================ 3 · Neon Pulse
// Anordnung A: ein Tunnel aus Neon-Polygonen, der auf den Betrachter zufliegt – Form und Anzahl der Ecken wechseln je
// Szene, die Ringe bauen sich als Bögen auf und lösen sich wieder (Pegel), drehen mit den Mitten, Ecken funkeln bei
// Höhen, der Fluchtpunkt wandert (Perspektivwechsel). Anordnung B: zwei ineinander gesetzte 3D-Körper (Würfel und
// Oktaeder) aus Leuchtkanten, die frei im Raum rotieren. Beides mit Zoom-Spuren im Feedback.

constant float3 cubeV[8] = {
    float3(-1.0, -1.0, -1.0), float3(1.0, -1.0, -1.0), float3(1.0, 1.0, -1.0), float3(-1.0, 1.0, -1.0),
    float3(-1.0, -1.0, 1.0), float3(1.0, -1.0, 1.0), float3(1.0, 1.0, 1.0), float3(-1.0, 1.0, 1.0)
};
constant int2 cubeE[12] = {
    int2(0, 1), int2(1, 2), int2(2, 3), int2(3, 0), int2(4, 5), int2(5, 6),
    int2(6, 7), int2(7, 4), int2(0, 4), int2(1, 5), int2(2, 6), int2(3, 7)
};
constant float3 octV[6] = {
    float3(1.5, 0.0, 0.0), float3(-1.5, 0.0, 0.0), float3(0.0, 1.5, 0.0), float3(0.0, -1.5, 0.0), float3(0.0, 0.0, 1.5), float3(0.0, 0.0, -1.5)
};
constant int2 octE[12] = {
    int2(0, 2), int2(0, 3), int2(0, 4), int2(0, 5), int2(1, 2), int2(1, 3),
    int2(1, 4), int2(1, 5), int2(2, 4), int2(4, 3), int2(3, 5), int2(5, 2)
};

static float3 neonHue(float h) {
    return saturate(cosPalette(h, float3(0.55, 0.45, 0.65), float3(0.45, 0.45, 0.35), float3(1.0, 1.0, 1.0), float3(0.85, 0.15, 0.55)));
}

static float sdNgon(float2 p, float r, float n) {
    float an = M_PI_F / n;
    float a = atan2(p.x, p.y);
    float bn = a - 2.0 * an * floor((a + an) / (2.0 * an));
    return length(p) * cos(bn) - r * cos(an);
}

static float3 neonTunnel(constant VisUniforms& u, float2 px, float2 res, float seed) {
    float m = min(res.x, res.y);
    float2 p = px - res * 0.5;
    float2 vp = float2(sin(u.c.y * 0.19 + seed * 5.0), cos(u.c.y * 0.15)) * m * 0.12;
    float sides = 4.0 + floor(seed * 4.0);              // 4…7 Ecken je Szene
    float speed = 0.45 + 0.5 * u.c.z;
    float tz = u.c.y * speed;
    float3 col = float3(0.0);
    for (int k = 0; k < 14; k++) {
        float fk = float(k);
        float z = fk + 1.0 - fract(tz);                  // 1 (vorn) … 15 (hinten)
        float ringId = fk + floor(tz);
        float scale = m * 0.55 / z;
        float2 q = (p - vp * (1.0 - 1.0 / z)) / scale;
        float twist = ringId * (0.18 + 0.25 * seed) + u.c.y * (0.2 + 0.5 * u.b.y) * (seed > 0.5 ? 1.0 : -1.0);
        q = rot2(twist) * q;
        float bandV = band(u, int(fmod(ringId * 7.0, 48.0)));
        float rr = 1.0 + 0.18 * bandV + 0.10 * u.c.x * exp(-fk * 0.6);
        float d = abs(sdNgon(q, rr, sides)) * scale;
        // Aufbauen und Auflösen: Bogen wächst mit dem Pegel und der Ringnummer
        float ang = (atan2(q.y, q.x) + M_PI_F) / (2.0 * M_PI_F);
        float build = saturate(0.25 + 1.1 * u.b.w + 0.4 * sin(ringId * 1.3 + u.c.y * 0.7));
        float arc = smoothstep(build, build - 0.03, fract(ang + ringId * 0.37));
        float lw = max(1.1, 3.2 / z);
        float fade = smoothstep(15.0, 9.0, z) * smoothstep(0.0, 1.2, z);
        float3 c = neonHue(ringId * 0.045 + seed + u.c.y * 0.01);
        col += c * glowLine(d, lw) * arc * fade * (0.45 + 0.8 * bandV);
        // Ecken funkeln (Höhen)
        float cornerA = 2.0 * M_PI_F / sides;
        float a2 = atan2(q.x, q.y);
        float sector = floor((a2 + cornerA * 0.5) / cornerA);
        float2 corner = float2(sin(sector * cornerA), cos(sector * cornerA)) * rr / cos(M_PI_F / sides) * cos(M_PI_F / sides);
        float dc = length(q - corner) * scale;
        col += mix(c, float3(1.0), 0.6) * exp(-dc / (lw * 1.8)) * u.d.z * fade * 0.9;
    }
    // Leitlinien vom Fluchtpunkt
    float2 pv = p - vp;
    float aa = atan2(pv.y, pv.x);
    float spokes = abs(fract(aa / (2.0 * M_PI_F) * sides * 2.0 + u.c.y * 0.02) - 0.5);
    col += neonHue(seed + 0.5) * smoothstep(0.02, 0.0, spokes) * 0.08 * smoothstep(0.0, m * 0.5, length(pv));
    return col;
}

static float3 neonSolids(constant VisUniforms& u, float2 px, float2 res, float seed) {
    float m = min(res.x, res.y);
    float2 p = (px - res * 0.5) / m;
    float3 col = float3(0.0);
    float t = u.c.y;
    for (int body = 0; body < 2; body++) {
        float fb = float(body);
        float3x3 R = rotY(t * (0.31 + 0.4 * u.b.y) * (body == 0 ? 1.0 : -0.7) + seed * 6.0) * rotX(t * 0.23 + fb) * rotZ(t * 0.11 * (seed - 0.5));
        float sc = (body == 0 ? 0.26 : 0.17) * (1.0 + 0.22 * u.d.x + 0.10 * u.c.x);
        float3 hueC = neonHue(seed + fb * 0.35 + t * 0.01);
        for (int e = 0; e < 12; e++) {
            float3 a3 = body == 0 ? octV[octE[e].x] : cubeV[cubeE[e].x];
            float3 b3 = body == 0 ? octV[octE[e].y] : cubeV[cubeE[e].y];
            a3 = R * a3 * sc;
            b3 = R * b3 * sc;
            float pa = 1.0 / (1.6 - a3.z);
            float pb = 1.0 / (1.6 - b3.z);
            float2 a2 = a3.xy * pa * 1.4;
            float2 b2 = b3.xy * pb * 1.4;
            float d = sdSegment(p, a2, b2) * m;
            float depth = 0.55 + 0.45 * saturate((a3.z + b3.z) * 1.2 + 0.5);
            float bandV = band(u, e * 4 + body * 2);
            col += hueC * glowLine(d, 1.4) * depth * (0.5 + 0.9 * bandV);
            // Ecken (Höhen)
            float dv = length(p - a2) * m;
            col += mix(hueC, float3(1.0), 0.7) * exp(-dv / 3.0) * (0.2 + 1.2 * u.d.z) * depth;
        }
    }
    // Ring aus Punkten um die Körper
    float r = length(p);
    float ang = atan2(p.y, p.x);
    float ringR = 0.42 + 0.03 * u.b.x;
    float dots = exp(-length(float2((fract(ang / (2.0 * M_PI_F) * 72.0 + t * 0.15) - 0.5) * 0.035, r - ringR)) * m / 2.2);
    col += neonHue(seed + 0.6) * dots * (0.2 + 0.8 * u.d.z);
    return col;
}

fragment float4 vis_neon_pulse(VSOut in [[stage_in]], constant VisUniforms& u [[buffer(0)]], texture2d<float> prev [[texture(0)]]) {
    float2 res = u.a.xy;
    float2 uv = in.uv;
    float2 px = uv * res;
    float aspect = res.x / res.y;
    SceneMix sm = sceneMix(u.d.w, 2);
    float m = min(res.x, res.y);

    // Grund: tiefes Blauschwarz, Vignette
    float2 c0 = (uv - 0.5) * float2(aspect, 1.0);
    float3 bg = mix(float3(0.018, 0.014, 0.040), float3(0.004, 0.003, 0.010), saturate(length(c0) * 1.4));

    // Feedback: in den Tunnel hinein zoomen (Spuren kommen auf den Betrachter zu) und leicht drehen
    float dir = sm.seed0 > 0.5 ? 1.0 : -1.0;
    float zoom = 0.965 - 0.04 * u.c.x;
    float2 cw = rot2(0.006 * dir + 0.01 * u.b.y * dir) * c0 * zoom;
    float2 wpos = float2(cw.x / aspect, cw.y) + 0.5;
    float3 trail = fbAt(prev, wpos);
    // Farbe der Spuren wandert langsam
    trail = mix(trail, trail.gbr, 0.012);
    float keep = 0.80 + 0.10 * u.c.z;
    float3 col = bg + trail * keep;

    float3 a = sm.i0 == 0 ? neonTunnel(u, px, res, sm.seed0) : neonSolids(u, px, res, sm.seed0);
    if (sm.t > 0.001) {
        float3 b = sm.i1 == 0 ? neonTunnel(u, px, res, sm.seed1) : neonSolids(u, px, res, sm.seed1);
        a = mix(a, b, sm.t);
    }
    col += a * 0.85;
    // Impuls: kurzer Lichtring aus der Mitte
    float r = length(px - res * 0.5);
    float rb = m * (0.08 + 0.7 * saturate(u.e.y * 1.6));
    col += neonHue(sm.seed0 + 0.2) * glowLine(abs(r - rb), 2.0) * exp(-u.e.y * 3.0) * u.d.x * 0.8;
    return float4(col, 1.0);
}

// ================================================================ 4 · Orbital Sound
// Echte 3D-Szene (Strahlen gegen Kugeln und Ebenen): ein leuchtender Kern (Bass), Ringe aus Teilchen mit
// Spektralstreifen, Monde auf geneigten, elliptischen Bahnen (Mitten bewegen und vergrößern sie), funkelnde Teilchen
// (Höhen), Sterne und Nebel. Anordnung A: Planetensystem mit sanft kreisender Kamera. Anordnung B: Armillarsphäre –
// Ringe in verschiedenen Ebenen, die um eigene Achsen kreisen.

static float sphereHit(float3 ro, float3 rd, float3 c, float r) {
    float3 oc = ro - c;
    float b = dot(oc, rd);
    float cc = dot(oc, oc) - r * r;
    float h = b * b - cc;
    if (h < 0.0) { return -1.0; }
    return -b - sqrt(h);
}

static float3 orbitalScene(constant VisUniforms& u, float2 uv, float2 res, float seed, int layout) {
    float aspect = res.x / res.y;
    float t = u.c.y;
    float camA = t * 0.06 + seed * 6.2831;
    float camTilt = layout == 0 ? 0.32 + 0.10 * sin(t * 0.05) : 0.55 + 0.25 * sin(t * 0.04);
    float dist = 7.0 - 0.6 * u.b.w;
    float3 ro = float3(sin(camA) * cos(camTilt), sin(camTilt), cos(camA) * cos(camTilt)) * dist;
    float3 fw = normalize(-ro);
    float3 rt = normalize(cross(float3(0.0, 1.0, 0.0), fw));
    float3 up = cross(fw, rt);
    float2 sp = (uv - 0.5) * float2(aspect, 1.0);
    float3 rd = normalize(fw * 1.9 + rt * sp.x + up * sp.y);

    // Hintergrund: Sterne und Nebel
    float3 col = float3(0.004, 0.006, 0.02);
    float2 sc = floor(uv * res / 2.6);
    col += step(0.9965, hash21(sc)) * (0.4 + 0.6 * hash21(sc + 4.0)) * 0.7;
    float neb = fbm(rd.xy * 2.2 + rd.z + seed * 9.0 + t * 0.01, 4);
    float3 nebC = cosPalette(seed + rd.y * 0.3, float3(0.4, 0.3, 0.5), float3(0.35, 0.25, 0.4), float3(1.0), float3(0.0, 0.2, 0.45));
    col += nebC * pow(neb, 3.0) * 0.35;

    // Kern
    float coreR = 0.62 + 0.28 * u.b.x + 0.10 * u.d.x;
    float3 coreCol = mix(mix(float3(1.0, 0.55, 0.72), accent(u), 0.45), float3(1.0, 0.9, 0.8), 0.25);
    float tNear = 1e9;
    float3 hitCol = float3(0.0);
    float tc = sphereHit(ro, rd, float3(0.0), coreR);
    if (tc > 0.0) {
        tNear = tc;
        float3 pnt = ro + rd * tc;
        float3 n = normalize(pnt);
        float fres = pow(1.0 - saturate(dot(n, -rd)), 2.5);
        float swirl = fbm(float2(atan2(n.z, n.x) * 2.0 + t * 0.3, n.y * 3.0 - t * 0.2), 4);
        hitCol = coreCol * (0.9 + 0.8 * swirl) * (0.85 + 0.6 * u.d.x) + float3(1.0) * fres * 0.6;
    }
    // Monde
    for (int k = 0; k < 6; k++) {
        float fk = float(k);
        float drive = k < 2 ? u.b.x : (k < 4 ? u.b.y : u.d.z);
        float rad = 1.7 + fk * 0.55;
        float speed = (0.55 - fk * 0.06) * (1.0 + 0.8 * u.b.y);
        float ang = t * speed + fk * 2.1 + seed * 4.0;
        float incl = (layout == 0 ? 0.12 : 0.9) * (hash11(fk + seed) - 0.5) * 2.0;
        float3 pos = float3(cos(ang) * rad, 0.0, sin(ang) * rad * (0.85 + 0.15 * sin(fk)));
        pos = rotZ(incl) * rotX(incl * 0.6) * pos;
        float r = 0.09 + 0.05 * fk * 0.4 + 0.16 * drive;
        float tm = sphereHit(ro, rd, pos, r);
        if (tm > 0.0 && tm < tNear) {
            tNear = tm;
            float3 pnt = ro + rd * tm;
            float3 n = normalize(pnt - pos);
            float3 l = normalize(-pnt);
            float lam = saturate(dot(n, l));
            float3 mc = cosPalette(fk * 0.17 + seed, float3(0.55), float3(0.4), float3(1.0), float3(0.0, 0.3, 0.6));
            float fres = pow(1.0 - saturate(dot(n, -rd)), 3.0);
            hitCol = mc * (0.08 + lam * 1.1) * (0.6 + 0.6 * u.b.w) + coreCol * pow(saturate(dot(reflect(rd, n), l)), 30.0) + mc * fres * 0.5;
        }
    }
    col = tNear < 1e8 ? hitCol : col;
    // Lichtschein um den Kern (Strahl am nächsten Punkt)
    float tc2 = max(dot(-ro, rd), 0.0);
    float dmin = length(ro + rd * tc2);
    col += coreCol * exp(-max(dmin - coreR, 0.0) * 1.8) * (0.25 + 0.6 * u.b.x) * (tNear > tc2 || tNear > 1e8 ? 1.0 : 0.4);

    // Ringe (durchscheinend, vor dem Treffer)
    for (int k = 0; k < 4; k++) {
        float fk = float(k);
        float3 nrm = layout == 0 ? float3(0.0, 1.0, 0.0) : float3(0.0, 1.0, 0.0);
        if (layout == 1) {
            nrm = rotX(t * (0.12 + 0.05 * fk) + fk * 1.1) * rotZ(fk * 0.8 + t * 0.07 * (fk - 1.5)) * nrm;
        } else {
            nrm = rotX(0.08 * fk + 0.05 * sin(t * 0.1 + fk)) * nrm;
        }
        float den = dot(rd, nrm);
        if (abs(den) < 1e-4) { continue; }
        float tr = -dot(ro, nrm) / den;
        if (tr <= 0.0 || tr > tNear) { continue; }
        float3 pnt = ro + rd * tr;
        float rr = length(pnt);
        float ringR = 1.35 + fk * 0.75 + 0.20 * (k == 0 ? u.b.x : (k == 3 ? u.d.z : u.b.y));
        float w = 0.10 + 0.05 * fk;
        float x = (rr - ringR) / w;
        if (abs(x) > 1.0) { continue; }
        float stripe = bandAt(u, saturate(0.5 + x * 0.5) * 0.5 + fk * 0.15);
        float edge = smoothstep(1.0, 0.7, abs(x));
        float grain = 0.6 + 0.4 * hash21(floor(float2(atan2(pnt.z, pnt.x) * 60.0, rr * 40.0)));
        float3 rc = cosPalette(fk * 0.21 + seed + 0.1, float3(0.55, 0.5, 0.6), float3(0.4), float3(1.0), float3(0.1, 0.35, 0.6));
        col += rc * edge * grain * (0.10 + 0.9 * stripe) * 0.55;
    }
    // Funkeln auf der äußeren Bahn (Höhen)
    float den = dot(rd, float3(0.0, 1.0, 0.0));
    if (abs(den) > 1e-4) {
        float tp = -dot(ro, float3(0.0, 1.0, 0.0)) / den;
        if (tp > 0.0 && tp < tNear) {
            float3 pnt = ro + rd * tp;
            float a = atan2(pnt.z, pnt.x) + t * 0.2;
            float rr = length(pnt);
            float2 cell = float2(floor(a * 30.0), floor(rr * 6.0));
            float sp2 = step(0.82, hash21(cell + floor(t * 3.0)));
            float2 f = float2(fract(a * 30.0), fract(rr * 6.0)) - 0.5;
            col += float3(0.8, 0.9, 1.0) * sp2 * exp(-length(f) * 9.0) * smoothstep(3.6, 4.8, rr) * u.d.z * 1.3;
        }
    }
    return col;
}

fragment float4 vis_orbital_sound(VSOut in [[stage_in]], constant VisUniforms& u [[buffer(0)]], texture2d<float> prev [[texture(0)]]) {
    float2 res = u.a.xy;
    float2 uv = in.uv;
    SceneMix sm = sceneMix(u.d.w, 2);
    float3 a = orbitalScene(u, uv, res, sm.seed0, sm.i0);
    if (sm.t > 0.001) {
        a = mix(a, orbitalScene(u, uv, res, sm.seed1, sm.i1), sm.t);
    }
    // Feedback: kurze Bewegungsspuren
    float3 trail = fbAt(prev, (uv - 0.5) * 0.997 + 0.5);
    float3 col = max(a, trail * (0.55 + 0.2 * u.c.z));
    return float4(col, 1.0);
}

// ================================================================ 5 · Prism Dimension
// Eine abstrakte Welt aus Licht und Glas: schwebende Kristalle (gestreckte Oktaeder, echte Schnittberechnung),
// die das vorige Bild brechen – je Farbkanal etwas anders (Dispersion), mit Fresnel-Reflexen und leuchtenden
// Kanten. Lichtstrahlen fächern sich spektral auf, Splitter funkeln. Bass dehnt die Kristalle, Mitten drehen und
// tragen sie, Höhen lassen Kanten glitzern; ruhige Passagen fließen, dichte Musik ordnet die Körper neu.
// Anordnung A: Kristallring. Anordnung B: ein großer Kristall mit Begleitern vor einem Kaleidoskop aus Licht.
// Im Feedback laufen die Farbkanäle verschieden schnell auseinander – prismatische Spuren.

struct CrystalHit {
    float t;
    float3 n;
    float edge;
};

static CrystalHit crystalHit(float3 ro, float3 rd, float3 center, float3x3 R, float3 scale) {
    CrystalHit h;
    h.t = -1.0;
    h.n = float3(0.0);
    h.edge = 0.0;
    // in lokale Koordinaten (gedreht, gestreckt)
    float3 o = transpose(R) * (ro - center) / scale;
    float3 d = transpose(R) * rd / scale;
    float tIn = -1e9, tOut = 1e9;
    float3 nIn = float3(0.0);
    float second = -1e9;
    for (int i = 0; i < 8; i++) {
        float3 pn = float3((i & 1) ? 1.0 : -1.0, (i & 2) ? 1.0 : -1.0, (i & 4) ? 1.0 : -1.0) * 0.57735;
        float den = dot(d, pn);
        float num = 0.57735 - dot(o, pn);
        if (abs(den) < 1e-6) {
            if (num < 0.0) { return h; }
            continue;
        }
        float tt = num / den;
        if (den < 0.0) {
            if (tt > tIn) { second = tIn; tIn = tt; nIn = pn; }
            else if (tt > second) { second = tt; }
        } else {
            tOut = min(tOut, tt);
        }
    }
    if (tIn > tOut || tOut < 0.0 || tIn < 0.0) { return h; }
    h.t = tIn;
    h.n = normalize(R * (nIn / scale));
    h.edge = smoothstep(0.05, 0.0, (tIn - second) * length(d));
    return h;
}

static float3 prismBackground(constant VisUniforms& u, float2 uv, float2 res, float seed, int layout) {
    float aspect = res.x / res.y;
    float2 p = (uv - 0.5) * float2(aspect, 1.0);
    if (layout == 1) {
        // Kaleidoskop: sechsfache Spiegelung
        float a = atan2(p.y, p.x);
        float r = length(p);
        float seg = M_PI_F / 3.0;
        a = abs(a - seg * floor(a / seg + 0.5));
        p = float2(cos(a), sin(a)) * r;
    }
    float t = u.c.y;
    float3 col = float3(0.006, 0.006, 0.018);
    // Lichtstrahlen aus einer wandernden Quelle, spektral aufgefächert
    float2 src = float2(-0.6 * aspect + 0.25 * sin(t * 0.05 + seed * 6.0), 0.55);
    float2 dv = p - src;
    float ang = atan2(dv.y, dv.x);
    float rays = 0.0;
    for (int k = 0; k < 3; k++) {
        float fk = float(k);
        float aa = ang * (9.0 + fk * 5.0) + t * (0.15 + 0.08 * fk) * (seed > 0.5 ? 1.0 : -1.0) + fk * 1.7;
        rays += pow(0.5 + 0.5 * sin(aa), 18.0 + fk * 10.0) * (0.6 - fk * 0.15);
    }
    float fall = exp(-length(dv) * 0.9);
    float3 spec = spectral(ang * 0.6 + t * 0.02 + seed);
    col += spec * rays * fall * (0.25 + 0.9 * u.b.w);
    // Weiche Lichtflächen (wandernde Ebenen aus Licht)
    float plane = fbm(p * 2.0 + float2(t * 0.05, -t * 0.03) + seed * 7.0, 4);
    col += spectral(plane * 0.8 + t * 0.015 + 0.3) * pow(plane, 4.0) * 0.6 * (0.4 + u.b.y);
    // Splitter (Höhen)
    float2 g = p * 14.0 + float2(t * 0.4, t * 0.25);
    float2 cell = floor(g);
    float2 f = fract(g) - 0.5;
    float rnd = hash21(cell + floor(t * 2.0));
    float shard = step(0.90, rnd) * smoothstep(0.18, 0.0, abs(f.x + f.y) + abs(f.x - f.y) * 0.3);
    col += spectral(rnd + t * 0.1) * shard * (0.1 + 1.4 * u.d.z);
    return col;
}

static float3 prismScene(constant VisUniforms& u, float2 uv, float2 res, float seed, int layout, texture2d<float> prev) {
    float aspect = res.x / res.y;
    float t = u.c.y;
    float3 bg = prismBackground(u, uv, res, seed, layout);
    float3 ro = float3(0.0, 0.0, 6.0);
    float2 sp = (uv - 0.5) * float2(aspect, 1.0);
    float3 rd = normalize(float3(sp, -1.8));
    float best = 1e9;
    float3 bn = float3(0.0);
    float bedge = 0.0;
    float bid = 0.0;
    int count = layout == 0 ? 6 : 5;
    for (int k = 0; k < count; k++) {
        float fk = float(k);
        float3 center;
        float3 scale;
        if (layout == 0) {
            float ang = fk / float(count) * 6.2831 + t * (0.10 + 0.12 * u.b.y);
            float rad = 1.9 + 0.25 * sin(t * 0.3 + fk);
            center = float3(cos(ang) * rad * 1.2, sin(ang) * rad * 0.62, sin(ang) * 0.9);
            scale = float3(0.42, 0.95, 0.42) * (1.0 + 0.30 * u.d.x + 0.12 * band(u, k * 7));
        } else if (k == 0) {
            center = float3(0.0, 0.0, 0.0);
            scale = float3(1.0, 1.55, 1.0) * (0.95 + 0.25 * u.b.x + 0.12 * u.d.x);
        } else {
            float ang = fk * 1.57 + t * 0.25 * (seed > 0.5 ? 1.0 : -1.0);
            center = float3(cos(ang) * 2.6, sin(ang * 1.3) * 1.2, sin(ang) * 1.4);
            scale = float3(0.28, 0.6, 0.28) * (1.0 + 0.4 * u.d.x);
        }
        float3x3 R = rotY(t * (0.22 + 0.06 * fk) + fk * 1.3 + seed * 5.0) * rotX(t * 0.17 + fk * 0.7) * rotZ(0.3 * sin(t * 0.13 + fk));
        CrystalHit h = crystalHit(ro, rd, center, R, scale);
        if (h.t > 0.0 && h.t < best) {
            best = h.t;
            bn = h.n;
            bedge = h.edge;
            bid = fk;
        }
    }
    if (best > 1e8) {
        return bg;
    }
    // Glas: Brechung des vorigen Bildes je Farbkanal verschieden (Dispersion), Fresnel-Reflex, Kanten
    float3 n = bn;
    float cosI = saturate(dot(n, -rd));
    float fres = 0.06 + 0.94 * pow(1.0 - cosI, 5.0);
    float2 off = n.xy * (0.045 + 0.03 * u.d.x);
    float r = fbAt(prev, uv + off * 1.00).r;
    float g = fbAt(prev, uv + off * 1.35).g;
    float b = fbAt(prev, uv + off * 1.70).b;
    float3 refr = float3(r, g, b);
    float3 inner = spectral(dot(n, float3(0.3, 0.6, 0.7)) * 1.5 + t * 0.03 + bid * 0.13 + seed);
    float3 col = refr * 0.85 + inner * (0.10 + 0.25 * u.b.w) + bg * 0.15;
    float3 l = normalize(float3(-0.5, 0.6, 0.6));
    float specL = pow(saturate(dot(reflect(rd, n), l)), 40.0);
    col += float3(1.0) * specL * (0.6 + 0.8 * u.d.z);
    col = mix(col, spectral(cosI * 2.0 + t * 0.05) * 0.9 + 0.3, fres * 0.6);
    col += mix(float3(1.0), spectral(bid * 0.2 + t * 0.1), 0.4) * bedge * (0.5 + 1.5 * u.d.z);
    return col;
}

fragment float4 vis_prism_dimension(VSOut in [[stage_in]], constant VisUniforms& u [[buffer(0)]], texture2d<float> prev [[texture(0)]]) {
    float2 res = u.a.xy;
    float2 uv = in.uv;
    float aspect = res.x / res.y;
    SceneMix sm = sceneMix(u.d.w, 2);
    float3 a = prismScene(u, uv, res, sm.seed0, sm.i0, prev);
    if (sm.t > 0.001) {
        a = mix(a, prismScene(u, uv, res, sm.seed1, sm.i1, prev), sm.t);
    }
    // Feedback: Farbkanäle zoomen verschieden stark – prismatische Spuren, die nach außen fließen
    float2 c0 = (uv - 0.5) * float2(aspect, 1.0);
    float spin = 0.003 * (sm.seed0 > 0.5 ? 1.0 : -1.0) + 0.004 * u.b.y;
    float2 cr = rot2(spin) * c0;
    float z = 0.992 - 0.015 * u.c.x;
    float tr = fbAt(prev, float2(cr.x * z / aspect, cr.y * z) + 0.5).r;
    float tg = fbAt(prev, float2(cr.x * (z - 0.004) / aspect, cr.y * (z - 0.004)) + 0.5).g;
    float tb = fbAt(prev, float2(cr.x * (z - 0.008) / aspect, cr.y * (z - 0.008)) + 0.5).b;
    float3 trail = float3(tr, tg, tb);
    float keep = 0.78 + 0.10 * u.c.z;
    float3 col = max(a, trail * keep);
    col = mix(col, a + trail * keep * 0.5, 0.5);
    return float4(col, 1.0);
}
"""#
}
