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

/// Ganzzahl-Hash für Gitterpunkte (gleichmäßig, ohne sichtbare Muster).
static float lhash(float2 i) {
    uint2 q = as_type<uint2>(int2(i));
    uint h = (q.x * 1597334677u) ^ (q.y * 3812015801u);
    h ^= h >> 15;
    h *= 0x2c1b3c6du;
    h ^= h >> 12;
    h *= 0x297a2d39u;
    h ^= h >> 15;
    return float(h) * 2.3283064e-10;
}

static float vnoise(float2 p) {
    float2 i = floor(p);
    float2 f = fract(p);
    float2 w = f * f * (3.0 - 2.0 * f);
    float a = lhash(i);
    float b = lhash(i + float2(1.0, 0.0));
    float c = lhash(i + float2(0.0, 1.0));
    float d = lhash(i + float2(1.0, 1.0));
    return mix(mix(a, b, w.x), mix(c, d, w.x), w.y);
}

/// Fraktales Rauschen; jede Oktave gedreht – keine Gitterkanten.
static float fbm(float2 p, int octaves) {
    float v = 0.0;
    float amp = 0.5;
    const float2x2 m = float2x2(float2(1.6, 1.2), float2(-1.2, 1.6));
    for (int k = 0; k < octaves; k++) {
        v += amp * vnoise(p);
        p = m * p + float2(1.7, 9.2);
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

/// Treffer eines Strahls mit einem gestreckten Oktaeder (Kristall, geometrischer Körper).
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
    // Hüllkugel: die meisten Strahlen gehen vorbei
    float br = max(scale.x, max(scale.y, scale.z));
    float3 oc = ro - center;
    float bb = dot(oc, rd);
    if (bb * bb - (dot(oc, oc) - br * br) < 0.0) { return h; }
    // in lokale Koordinaten (gedreht, gestreckt)
    float3 o = transpose(R) * oc / scale;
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
// gespiegelt und gemischt, hinten die langsam fallenden Spitzen), aus den Balken steigen Lichtfunken (Höhen).
// Anordnung B: ein Glasring – außen das Spektrum, innen die Spitzen gegenläufig, in der Mitte eine Glaslinse, die das
// Bild vergrößert. Anordnung C: Spektrum-Tunnel – jeder Augenblick wird zu einem Ring, der auf den Betrachter zufliegt.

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
    float3 fill = mix(bc * mix(0.80, 0.62, dark), mix(bc, float3(1.0), mix(0.22, 0.50, dark)), t);
    float3 c = fill + spec * mix(0.55, 0.9, dark) + rim * 0.40 * dark;
    c = mix(c, bc * 0.5, rim * (1.0 - dark) * 0.55);
    float a = inside * (mix(0.76, 0.62, dark) + rim * 0.30) * alphaScale;
    acc = acc * (1.0 - a) + c * a;
    accA = accA + a * (1.0 - accA);
}

static void spectrumFloor(constant VisUniforms& u, float2 px, float2 res, float dark, float seed,
                          thread float3& acc, thread float& accA, thread float3& glow) {
    float W = res.x, H = res.y;
    float high = u.d.z;
    float horizon = H * 0.52;
    for (int k = 2; k >= 0; k--) {
        float s = 1.0 / (1.0 + 0.8 * float(k));
        float base = horizon - (horizon - H * 0.13) * s;
        float span = W * 0.92 * s;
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
            // Lichtfunken steigen aus den vorderen Balken (Höhen)
            if (k == 0) {
                float fi = float(bi);
                float ph = fract(u.a.z * (0.32 + 0.22 * hash11(fi)) + hash11(fi * 3.1 + seed));
                float sy = base + h + ph * H * 0.32;
                float sx = cx + sin(ph * 6.0 + fi) * bw * 0.6;
                float sd = length(float2(px.x - sx, px.y - sy));
                glow += mix(bc, float3(1.0), 0.45) * exp(-sd / 2.0) * (1.0 - ph) * smoothstep(0.08, 0.3, v) * (0.15 + 1.5 * u.d.z) * 0.55;
            }
        }
        // Lichtkante des Glasbodens
        glow += mix(float3(1.0), accent(u), 0.3) * exp(-abs(px.y - base) / 1.4) * 0.10 * alphaScale * smoothstep(0.0, W * 0.1, min(px.x - left, left + span - px.x));
    }
}

static void spectrumRadial(constant VisUniforms& u, float2 px, float2 res, float dark, float seed,
                           thread float3& acc, thread float& accA, thread float3& glow) {
    float m = min(res.x, res.y);
    float2 p = px - res * 0.5;
    float dir = seed > 0.5 ? 1.0 : -1.0;
    float high = u.d.z;
    float r0 = m * (0.20 + 0.025 * u.d.x);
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
    glow += mix(float3(1.0), accent(u), 0.3) * exp(-abs(r - r0) / 1.6) * (0.35 + 0.65 * u.c.x) * mix(0.6, 1.0, dark);
}

static void spectrumTunnel(constant VisUniforms& u, float2 px, float2 res, float dark, float seed,
                           thread float3& acc, thread float& accA, thread float3& glow) {
    float m = min(res.x, res.y);
    float2 vp = res * 0.5 + float2(sin(u.c.y * 0.21 + seed * 6.0), cos(u.c.y * 0.17 + seed)) * m * 0.06;
    float2 p = px - vp;
    float r = length(p);
    float r0 = m * (0.050 + 0.012 * u.d.x);
    if (r > r0 + m * 0.16) { return; }
    float spin = u.c.y * 0.18 * (seed > 0.5 ? 1.0 : -1.0);
    float ang = atan2(p.y, p.x) + spin;
    float slots = 72.0;
    float a01 = fract(ang / (2.0 * M_PI_F) + 1.0);
    float slot = floor(a01 * slots);
    float local = fract(a01 * slots) - 0.5;
    int bi = int(abs(slot - slots * 0.5) / (slots * 0.5) * 47.0);
    float v = band(u, bi);
    float len = m * (0.010 + 0.12 * v);
    float hw = M_PI_F * r / slots * 0.56;
    float2 bp = float2(local * 2.0 * M_PI_F * r / slots, r - r0);
    float3 bc = glassColor(float(bi) / 47.0 + u.c.y * 0.015, u, seed);
    glassBar(acc, accA, bp, float2(0.0, len * 0.5), max(hw, 0.6), len * 0.5, bc, dark, u.d.z, 1.0);
    glow += bc * exp(-abs(r - r0 - len) / 3.0) * exp(-abs(bp.x) / (hw * 2.0 + 1.0)) * v * 0.22;
    glow += mix(float3(1.0), accent(u), 0.4) * exp(-abs(r - r0) / 1.2) * (0.35 + 0.8 * u.c.x) * mix(0.6, 1.0, dark);
    // Schlag: ein heller Ring, der als eigener Ring durch den Tunnel fliegt
    glow += mix(glassColor(u.e.z * 0.13, u, seed), float3(1.0), 0.3) * exp(-abs(r - r0 - m * 0.02) / 2.2) * exp(-u.e.y * 9.0) * (0.3 + u.d.x) * 0.9;
}

/// Feedback je Anordnung: A – Spuren steigen sanft auf; B – fließen aus dem Ring nach außen und drehen;
/// C – der Tunnel fliegt auf den Betrachter zu.
static float2 spectrumWarp(int layout, float2 uv, float aspect, float seed, constant VisUniforms& u) {
    float2 c0 = uv - 0.5;
    if (layout == 0) {
        return float2(c0.x * (0.998 - 0.003 * u.d.x), c0.y - 0.0011 - 0.0022 * u.d.x) + 0.5;
    }
    float dir = seed > 0.5 ? 1.0 : -1.0;
    if (layout == 1) {
        float2 cb = float2(c0.x * aspect, c0.y);
        cb = rot2(0.003 * dir) * cb * (0.993 - 0.010 * u.c.x);
        return float2(cb.x / aspect, cb.y) + 0.5;
    }
    float2 vp = float2(sin(u.c.y * 0.21 + seed * 6.0), cos(u.c.y * 0.17 + seed)) * 0.06;
    float2 ct = float2(c0.x * aspect, c0.y) - vp;
    ct = rot2(0.005 * dir + 0.007 * u.b.y * dir) * ct * (0.972 - 0.018 * u.c.x);
    ct += vp;
    return float2(ct.x / aspect, ct.y) + 0.5;
}

static void spectrumLayout(int layout, constant VisUniforms& u, float2 px, float2 res, float dark, float seed,
                           thread float3& acc, thread float& accA, thread float3& glow) {
    if (layout == 0) { spectrumFloor(u, px, res, dark, seed, acc, accA, glow); }
    else if (layout == 1) { spectrumRadial(u, px, res, dark, seed, acc, accA, glow); }
    else { spectrumTunnel(u, px, res, dark, seed, acc, accA, glow); }
}

fragment float4 vis_spectrum_glass(VSOut in [[stage_in]], constant VisUniforms& u [[buffer(0)]], texture2d<float> prev [[texture(0)]]) {
    float2 res = u.a.xy;
    float2 uv = in.uv;
    float2 px = uv * res;
    float dark = u.a.w;
    float aspect = res.x / res.y;
    SceneMix sm = sceneMix(u.d.w, 3);

    // Hintergrund
    float3 bg = mix(mix(float3(0.89, 0.88, 0.96), float3(0.975, 0.97, 0.99), uv.y),
                    mix(float3(0.010, 0.010, 0.028), float3(0.050, 0.045, 0.095), uv.y), dark);
    float2 gd = (uv - float2(0.5, 0.36)) * float2(aspect, 1.5);
    bg += mix(accent(u), float3(0.55, 0.45, 1.0), 0.35) * exp(-dot(gd, gd) * 2.4) * (0.05 + 0.16 * u.b.x) * mix(0.7, 1.2, dark);

    // Feedback
    float3 t0 = fbAt(prev, spectrumWarp(sm.i0, uv, aspect, sm.seed0, u));
    float3 trail = t0;
    if (sm.t > 0.001) { trail = mix(t0, fbAt(prev, spectrumWarp(sm.i1, uv, aspect, sm.seed1, u)), sm.t); }
    float k0 = sm.i0 == 2 ? mix(0.80, 0.87, dark) : mix(0.70, 0.82, dark);
    float k1 = sm.i1 == 2 ? mix(0.80, 0.87, dark) : mix(0.70, 0.82, dark);
    float keep = mix(k0, k1, sm.t) + 0.04 * u.c.z;
    float3 col = mix(bg, trail, keep);

    // Glaslinse in der Mitte des Rings: vergrößert das Bild (unendliche Spiegelung)
    float lensW = (sm.i0 == 1 ? 1.0 - sm.t : 0.0) + (sm.i1 == 1 ? sm.t : 0.0);
    if (lensW > 0.001) {
        float m = min(res.x, res.y);
        float rl = length(px - res * 0.5);
        float r0 = m * (0.20 + 0.025 * u.d.x);
        float lens = smoothstep(r0 * 0.93, r0 * 0.86, rl) * lensW;
        if (lens > 0.0) {
            float2 c0 = (uv - 0.5);
            float zoomL = 0.62 + 0.12 * u.b.x;
            float3 inner = fbAt(prev, 0.5 + rot2(0.02) * c0 * zoomL);
            float3 glass = mix(accent(u), float3(0.6, 0.55, 1.0), 0.4) * (0.025 + 0.05 * u.c.x) * mix(0.5, 1.0, dark);
            float rim = smoothstep(r0 * 0.70, r0 * 0.90, rl);
            float3 lensBg = mix(float3(0.95, 0.94, 0.98), float3(0.02, 0.02, 0.05), dark);
            col = mix(col, mix(lensBg, inner, 0.72) + glass + rim * 0.08 * mix(float3(0.3), float3(1.0), dark), lens);
        }
    }

    float3 acc = float3(0.0);
    float accA = 0.0;
    float3 glow = float3(0.0);
    spectrumLayout(sm.i0, u, px, res, dark, sm.seed0, acc, accA, glow);
    if (sm.t > 0.001) {
        float3 acc1 = float3(0.0);
        float accA1 = 0.0;
        float3 glow1 = float3(0.0);
        spectrumLayout(sm.i1, u, px, res, dark, sm.seed1, acc1, accA1, glow1);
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
// Ringwellen von jedem Bass-Impuls, das Spektrum als Form der Oberfläche; farbige Höhenlinien zeigen die Tiefe,
// Polarlichter am Himmel spiegeln sich im Wasser. Anordnung B: Bahnen aus Licht wie Seide – sechs Wellenbänder in
// der Tiefe, jedes von einem anderen Frequenzbereich bewegt; Bass-Impulse laufen als Woge hindurch.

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

static float3 waveSky(float2 uv, float hz, float dark, float3 lightCol, float2 sun, float aspect, constant VisUniforms& u, float seed) {
    float above = saturate((uv.y - hz) * 2.5);
    float3 sky = mix(mix(float3(0.80, 0.87, 0.97), float3(0.96, 0.95, 0.99), above),
                     mix(float3(0.035, 0.05, 0.13), float3(0.004, 0.004, 0.022), above), dark);
    float2 d = (uv - sun) * float2(aspect, 1.0);
    sky += lightCol * (exp(-length(d) * 9.0) * 0.8 + exp(-length(d) * 2.5) * 0.22) * mix(0.6, 1.0, dark);
    // Polarlichter: zwei Vorhänge, Farbe und Stärke aus dem Spektrum
    float t = u.c.y;
    float x = uv.x * aspect;
    for (int k = 0; k < 2; k++) {
        float fk = float(k);
        float edge = hz + 0.10 + 0.11 * fk + 0.06 * sin(x * (1.1 + 0.4 * fk) + t * (0.12 + 0.05 * fk) + seed * 6.0) + 0.025 * sin(x * 3.7 - t * 0.3);
        float hgt = uv.y - edge;
        float curtain = smoothstep(-0.012, 0.02, hgt) * exp(-max(hgt, 0.0) * (5.0 - 1.5 * fk));
        float streak = 0.3 + 0.7 * vnoise(float2(x * 14.0 + t * 0.25 * (fk + 1.0), fk * 7.0));
        float3 ac = saturate(cosPalette(x * 0.10 + fk * 0.33 + seed + t * 0.01, float3(0.5), float3(0.5), float3(1.0), float3(0.0, 0.33, 0.67)));
        float amp = 0.15 + 0.7 * bandAt(u, fract(x * 0.07 + fk * 0.4 + 0.1));
        sky += ac * curtain * streak * amp * mix(0.25, 0.9, dark);
    }
    return sky;
}

static float3 liquidOcean(constant VisUniforms& u, float2 uv, float2 res, float dark, float seed) {
    float aspect = res.x / res.y;
    float hz = 0.60 + 0.03 * sin(u.c.y * 0.11);
    float3 lightCol = mix(cosPalette(seed, float3(0.6), float3(0.4), float3(1.0), float3(0.0, 0.25, 0.5)), accent(u), 0.25);
    float2 sun = float2(0.5 + 0.25 * sin(u.c.y * 0.07 + seed * 6.0), hz + 0.12);
    if (uv.y >= hz) {
        return waveSky(uv, hz, dark, lightCol, sun, aspect, u, seed);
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
    // Spiegelung des Himmels (mit Polarlichtern), von den Wellen verzerrt
    float2 ruv = float2(uv.x + n.x * 0.06, hz + dy * 0.9 + n.z * 0.035 + (1.0 - n.y) * 0.05);
    float3 refl = waveSky(ruv, hz, dark, lightCol, sun, aspect, u, seed);
    float3 deep = mix(float3(0.12, 0.35, 0.65), float3(0.008, 0.04, 0.11), dark);
    float3 col = mix(deep, refl * 1.1, fres);
    col += lightCol * spec * 1.4;
    // Höhenlinien in Spektralfarben: leuchtende Konturen zeigen die Form der Klangwelt
    float iso = abs(fract(h * 5.0 + u.c.y * 0.1) - 0.5);
    float lines = smoothstep(0.07, 0.0, iso) * (0.25 + 0.85 * u.b.y);
    float3 lineCol = saturate(cosPalette(h * 0.7 + w.x * 0.03 + u.c.y * 0.02 + seed, float3(0.5), float3(0.5), float3(1.0), float3(0.0, 0.33, 0.67)));
    col += lineCol * lines * exp(-z * 0.06) * mix(0.30, 0.85, dark);
    // Kämme leuchten bei Bass
    col += lightCol * smoothstep(0.35, 0.8, h) * (0.2 + 0.8 * u.d.x) * 0.45;
    // Dunst zum Horizont
    float fog = 1.0 - exp(-z * 0.035);
    col = mix(col, waveSky(float2(uv.x, hz + 0.001), hz, dark, lightCol, sun, aspect, u, seed) * 0.9, fog);
    return col;
}

static float silkY(float xs, float fk, float ph, float amp, float high) {
    return amp * (sin(xs * (1.6 + 0.3 * fk) + ph) + 0.5 * sin(xs * (3.1 + 0.5 * fk) - ph * 1.3) + 0.3 * high * sin(xs * 6.3 + ph * 2.1));
}

static float3 liquidSilk(constant VisUniforms& u, float2 uv, float2 res, float dark, float seed) {
    float aspect = res.x / res.y;
    float t = u.c.y;
    float H = res.y;
    float3 col = mix(mix(float3(0.90, 0.92, 0.985), float3(0.95, 0.95, 0.995), uv.y),
                     mix(float3(0.004, 0.006, 0.028), float3(0.025, 0.018, 0.065), uv.y), dark);
    float x = (uv.x - 0.5) * aspect;
    for (int k = 5; k >= 0; k--) {          // hinten nach vorn
        float fk = float(k);
        float depth = 1.0 + fk * 0.32;
        float xs = x * depth + fk * 0.7;
        float range = 0.04 + 0.86 * (fk / 5.0);   // vorn Bass, hinten Höhen
        float drive = bandAt(u, range);
        float amp = (0.035 + 0.17 * drive + 0.04 * u.b.w) / depth;
        float ph = t * (0.55 + 0.22 * fk) * (k % 2 == 0 ? 1.0 : -1.0) + fk * 1.3 + seed * 5.0;
        float y0 = 0.5 + (fk - 2.5) * 0.075 + 0.05 * sin(t * 0.13 + fk * 1.7 + seed * 6.0);
        // Bass-Impuls: Woge läuft durch das Band (abwechselnd von links und rechts)
        float dirB = (k % 2 == 0) ? 1.0 : -1.0;
        float pos = dirB * (-aspect * 0.75 + u.e.y * 1.5 * aspect);
        float bump = exp(-(x - pos) * (x - pos) * 9.0) * exp(-u.e.y * 1.3) * (0.3 + u.d.x) * 0.13 / depth;
        float e = 0.004;
        float yc = y0 + silkY(xs, fk, ph, amp, u.d.z) + bump;
        float yr = y0 + silkY(xs + e * depth, fk, ph, amp, u.d.z) + exp(-(x + e - pos) * (x + e - pos) * 9.0) * exp(-u.e.y * 1.3) * (0.3 + u.d.x) * 0.13 / depth;
        float slope = (yr - yc) / e;
        float th = (0.05 + 0.12 * drive + 0.03 * u.b.w) / sqrt(depth) * (0.75 + 0.25 * sin(xs * 2.0 + ph * 0.7));
        float s = (yc - uv.y) / max(th, 1e-3);
        float3 rc = saturate(cosPalette(fk * 0.14 + seed + t * 0.008, float3(0.55, 0.5, 0.62), float3(0.45, 0.42, 0.38), float3(1.0), float3(0.0, 0.22, 0.5)));
        rc = mix(rc, accent(u), 0.15);
        float fog = mix(1.0, 0.55, fk / 5.0);
        if (s > 0.0 && s < 1.0) {
            // Falten: Licht entlang der Neigung, Glanzstreifen
            float fold = 0.5 + 0.5 * sin(slope * 2.2 + s * 3.0 + ph * 0.5);
            float sheen = pow(fold, 8.0);
            float3 body = rc * mix(0.55, 0.45, dark) * (0.6 + 0.6 * fold) + float3(1.0) * sheen * (0.25 + 0.5 * drive) * mix(0.5, 1.0, dark);
            float alpha = (0.30 + 0.40 * (1.0 - s)) * fog * smoothstep(0.0, 0.08, s) * mix(0.85, 1.0, dark);
            if (dark < 0.5) { body = mix(body, rc * 0.55, 0.5); }
            col = mix(col, body, alpha);
        }
        // Leuchtende Oberkante
        float dpx = abs(uv.y - yc) * H / sqrt(1.0 + slope * slope);
        col += mix(rc, float3(1.0), 0.35) * glowLine(dpx, 1.1 + 0.6 * (1.0 - fk / 5.0)) * (0.35 + 0.9 * drive) * fog * mix(0.45, 1.0, dark);
    }
    return col;
}

fragment float4 vis_liquid_waves(VSOut in [[stage_in]], constant VisUniforms& u [[buffer(0)]], texture2d<float> prev [[texture(0)]]) {
    float2 res = u.a.xy;
    float2 uv = in.uv;
    float dark = u.a.w;
    SceneMix sm = sceneMix(u.d.w, 2);

    float3 a = sm.i0 == 0 ? liquidOcean(u, uv, res, dark, sm.seed0) : liquidSilk(u, uv, res, dark, sm.seed0);
    if (sm.t > 0.001) {
        float3 b = sm.i1 == 0 ? liquidOcean(u, uv, res, dark, sm.seed1) : liquidSilk(u, uv, res, dark, sm.seed1);
        a = mix(a, b, sm.t);
    }
    // Feedback: das Meer verwischt leicht (Bewegungsunschärfe), die Seide zieht weiche Schleier nach oben
    float silkW = sm.i0 == 1 ? 1.0 - sm.t : sm.t;
    float2 wS = uv + float2(0.0006 * sin(u.c.y * 0.7), -0.0016);
    float2 wpos = mix(uv, wS, silkW);
    float3 trail = fbAt(prev, wpos);
    float keep = mix(0.30, 0.62, silkW) * mix(0.85, 1.0, dark);
    float3 blendT = dark > 0.5 ? max(a, trail) : min(a, trail);
    float3 col = mix(a, blendT, keep);
    return float4(col, 1.0);
}

// ================================================================ 3 · Neon Pulse
// Anordnung A: ein Tunnel aus Neon-Polygonen, der auf den Betrachter zufliegt – Form und Anzahl der Ecken wechseln je
// Szene, die Ringe bauen sich als Bögen auf und lösen sich wieder (Pegel), drehen mit den Mitten, Ecken funkeln bei
// Höhen, der Fluchtpunkt wandert (Perspektivwechsel). Anordnung B: zwei ineinander gesetzte 3D-Körper (Würfel und
// Oktaeder) aus Leuchtkanten, die frei im Raum rotieren. Jede Szene hat ihre eigene Farbfamilie; Zoom-Spuren im
// Feedback.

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

/// Satte Neonfarbe auf dem Farbkreis (0…1).
static float3 neonHue(float h) {
    float3 c = 0.5 + 0.5 * cos(6.2831853 * (h + float3(0.0, 0.33, 0.67)));
    return pow(c, float3(1.5)) * 1.25;
}

/// Grundton einer Szene: Magenta, Cyan, Violett, Gold, Grün-Blau – gut unterscheidbare Familien.
static float neonBase(float seed) {
    return fract(0.78 + floor(seed * 5.0) * 0.21);
}

static float3 neonTunnel(constant VisUniforms& u, float2 px, float2 res, float seed) {
    float m = min(res.x, res.y);
    float2 p = px - res * 0.5;
    float2 vp = float2(sin(u.c.y * 0.19 + seed * 5.0), cos(u.c.y * 0.15)) * m * 0.12;
    float sides = 4.0 + floor(seed * 4.0);              // 4…7 Ecken je Szene
    float an = M_PI_F / sides;
    float speed = 0.45 + 0.5 * u.c.z;
    float tz = u.c.y * speed;
    float base = neonBase(seed);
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
        float lq = length(q);
        float lw = max(1.1, 3.2 / z);
        float dEst = abs(lq - rr) * scale;
        if (dEst > lw * 40.0 + scale * 0.45) { continue; }
        float a2 = atan2(q.x, q.y);
        float bn = a2 - 2.0 * an * floor((a2 + an) / (2.0 * an));
        float d = abs(lq * cos(bn) - rr * cos(an)) * scale;
        // Aufbauen und Auflösen: Bogen wächst mit dem Pegel und der Ringnummer
        float ang = (a2 + M_PI_F) / (2.0 * M_PI_F);
        float build = saturate(0.25 + 1.1 * u.b.w + 0.4 * sin(ringId * 1.3 + u.c.y * 0.7));
        float arc = smoothstep(build, build - 0.03, fract(ang + ringId * 0.37));
        float fade = smoothstep(15.0, 9.0, z) * smoothstep(0.0, 1.2, z);
        float3 c = neonHue(base + 0.10 * sin(ringId * 0.55) + 0.05 * bandV);
        col += c * glowLine(d, lw) * arc * fade * (0.40 + 0.7 * bandV);
        // Ecken funkeln (Höhen)
        float vk = floor(a2 / (2.0 * an));
        float va = (vk + 0.5) * 2.0 * an;
        float2 corner = float2(sin(va), cos(va)) * rr;
        float dc = length(q - corner) * scale;
        col += mix(c, float3(1.0), 0.6) * exp(-dc / (lw * 1.8)) * u.d.z * fade * 0.8;
    }
    // Leitlinien vom Fluchtpunkt
    float2 pv = p - vp;
    float aa = atan2(pv.y, pv.x);
    float spokes = abs(fract(aa / (2.0 * M_PI_F) * sides * 2.0 + u.c.y * 0.02) - 0.5);
    col += neonHue(base + 0.5) * smoothstep(0.02, 0.0, spokes) * 0.07 * smoothstep(0.0, m * 0.5, length(pv));
    return col;
}

static float3 neonSolids(constant VisUniforms& u, float2 px, float2 res, float seed) {
    float m = min(res.x, res.y);
    float2 p = (px - res * 0.5) / m;
    float3 col = float3(0.0);
    float t = u.c.y;
    float base = neonBase(seed);
    for (int body = 0; body < 2; body++) {
        float fb = float(body);
        float3x3 R = rotY(t * (0.31 + 0.4 * u.b.y) * (body == 0 ? 1.0 : -0.7) + seed * 6.0) * rotX(t * 0.23 + fb) * rotZ(t * 0.11 * (seed - 0.5));
        float sc = (body == 0 ? 0.26 : 0.17) * (1.0 + 0.22 * u.d.x + 0.10 * u.c.x);
        float3 hueC = neonHue(base + fb * 0.5 + 0.04 * sin(t * 0.1));
        int nv = body == 0 ? 6 : 8;
        float2 P[8];
        float Z[8];
        for (int i = 0; i < nv; i++) {
            float3 v3 = R * (body == 0 ? octV[i] : cubeV[i]) * sc;
            P[i] = v3.xy * (1.4 / (1.6 - v3.z));
            Z[i] = v3.z;
            // Ecken (Höhen)
            float dv = length(p - P[i]) * m;
            float depth = 0.55 + 0.45 * saturate(v3.z * 2.4 + 0.5);
            col += mix(hueC, float3(1.0), 0.7) * exp(-dv / 3.0) * (0.25 + 1.6 * u.d.z) * depth;
        }
        for (int e = 0; e < 12; e++) {
            int2 ed = body == 0 ? octE[e] : cubeE[e];
            float d = sdSegment(p, P[ed.x], P[ed.y]) * m;
            if (d > 60.0) { continue; }
            float depth = 0.55 + 0.45 * saturate((Z[ed.x] + Z[ed.y]) * 1.2 + 0.5);
            float bandV = band(u, e * 4 + body * 2);
            col += hueC * glowLine(d, 1.4) * depth * (0.45 + 0.8 * bandV);
        }
    }
    // Ring aus Punkten um die Körper
    float r = length(p);
    float ang = atan2(p.y, p.x);
    float ringR = 0.42 + 0.03 * u.b.x;
    float dots = exp(-length(float2((fract(ang / (2.0 * M_PI_F) * 72.0 + t * 0.15) - 0.5) * 0.035, r - ringR)) * m / 2.2);
    col += neonHue(base + 0.25) * dots * (0.2 + 0.8 * u.d.z);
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
    float3 trail = max(fbAt(prev, wpos) - bg, 0.0);
    // Farbe der Spuren wandert langsam
    trail = mix(trail, trail.gbr, 0.012);
    float keep = 0.66 + 0.12 * u.c.z;
    float3 col = bg + trail * keep;

    float3 a = sm.i0 == 0 ? neonTunnel(u, px, res, sm.seed0) : neonSolids(u, px, res, sm.seed0);
    if (sm.t > 0.001) {
        float3 b = sm.i1 == 0 ? neonTunnel(u, px, res, sm.seed1) : neonSolids(u, px, res, sm.seed1);
        a = mix(a, b, sm.t);
    }
    col += a * 0.75;
    // Impuls: kurzer Lichtring aus der Mitte
    float r = length(px - res * 0.5);
    float rb = m * (0.08 + 0.7 * saturate(u.e.y * 1.6));
    col += neonHue(neonBase(sm.seed0) + 0.15) * glowLine(abs(r - rb), 2.0) * exp(-u.e.y * 3.0) * u.d.x * 0.7;
    return float4(col, 1.0);
}

// ================================================================ 4 · Orbital Sound
// Echte 3D-Szene (Strahlen gegen Kugeln und Ebenen): ein Plasmakern (Bass) mit einer Korona aus Strahlen, die das
// Spektrum rund um den Kern zeigen, Ringe mit Spektralstreifen (jeder Ring ein Frequenzbereich), Monde auf geneigten,
// elliptischen Bahnen (Mitten bewegen und vergrößern sie), funkelnde Teilchen (Höhen), Sterne und Nebel; die Kamera
// kreist, Bass-Impulse lassen sie kurz heranrücken. Anordnung A: Planetensystem. Anordnung B: Armillarsphäre – Ringe
// in verschiedenen Ebenen, die um eigene Achsen kreisen.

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
    float camA = t * 0.09 + seed * 6.2831;
    float camTilt = layout == 0 ? 0.30 + 0.12 * sin(t * 0.06) : 0.50 + 0.25 * sin(t * 0.05);
    float dist = 7.4 - 0.5 * u.b.w - 0.45 * u.c.x;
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

    // Kern: Plasma mit Randverdunkelung und leuchtendem Saum
    float coreR = 0.40 + 0.10 * u.b.x + 0.08 * u.d.x;
    float3 coreCol = saturate(mix(mix(float3(1.0, 0.50, 0.70), accent(u), 0.45), cosPalette(seed, float3(0.6), float3(0.4), float3(1.0), float3(0.0, 0.3, 0.6)), 0.35));
    float tNear = 1e9;
    float3 hitCol = float3(0.0);
    float tc = sphereHit(ro, rd, float3(0.0), coreR);
    if (tc > 0.0) {
        tNear = tc;
        float3 pnt = ro + rd * tc;
        float3 n = normalize(pnt);
        float mu = saturate(dot(n, -rd));
        float3 q = rotY(t * 0.25) * n;
        float swirl = fbm(q.xz * 2.6 / (1.2 - q.y * 0.3) + float2(t * 0.15, -t * 0.1), 4);
        float cells = smoothstep(0.35, 0.75, swirl);
        float3 hot = mix(coreCol, float3(1.0, 0.92, 0.85), 0.55);
        hitCol = mix(coreCol * 0.45, hot, cells * (0.55 + 0.45 * u.d.x)) * (0.55 + 0.45 * mu);
        hitCol += coreCol * pow(1.0 - mu, 2.0) * (0.6 + 0.6 * u.b.x);
    }
    // Monde
    for (int k = 0; k < 6; k++) {
        float fk = float(k);
        float drive = k < 2 ? u.b.x : (k < 4 ? u.b.y : u.d.z);
        float rad = 1.35 + fk * 0.42;
        float speed = (0.85 - fk * 0.09) * (1.0 + 0.9 * u.b.y);
        float ang = t * speed + fk * 2.1 + seed * 4.0;
        float incl = (layout == 0 ? 0.14 : 0.9) * (hash11(fk + seed) - 0.5) * 2.0;
        float3 pos = float3(cos(ang) * rad, 0.0, sin(ang) * rad * (0.85 + 0.15 * sin(fk)));
        pos = rotZ(incl) * rotX(incl * 0.6) * pos;
        float r = 0.07 + 0.02 * fk + 0.10 * drive;
        float tm = sphereHit(ro, rd, pos, r);
        if (tm > 0.0 && tm < tNear) {
            tNear = tm;
            float3 pnt = ro + rd * tm;
            float3 n = normalize(pnt - pos);
            float3 l = normalize(-pnt);
            float lam = saturate(dot(n, l));
            float3 mc = cosPalette(fk * 0.17 + seed, float3(0.55), float3(0.4), float3(1.0), float3(0.0, 0.3, 0.6));
            float fres = pow(1.0 - saturate(dot(n, -rd)), 3.0);
            hitCol = mc * (0.06 + lam * 1.0) * (0.6 + 0.5 * u.b.w) + coreCol * pow(saturate(dot(reflect(rd, n), l)), 30.0) * 0.8 + mc * fres * 0.45;
        }
    }
    // Geometrische Körper: zwei Kristall-Oktaeder auf weiten, schrägen Ellipsen (Mitten drehen, Bass dehnt)
    for (int k = 0; k < 2; k++) {
        float fk = float(k);
        float ang = -t * (0.38 + 0.12 * fk) * (1.0 + 0.6 * u.b.y) + fk * 3.1 + seed * 2.0;
        float3 pos = float3(cos(ang) * (2.9 + 0.5 * fk), 0.0, sin(ang) * (1.9 + 0.3 * fk));
        pos = rotX(layout == 0 ? 0.25 - 0.5 * fk : 0.9 * (fk - 0.5)) * rotZ(0.35 * (fk - 0.5)) * pos;
        float3x3 Rb = rotY(t * (0.9 + 0.4 * fk)) * rotX(t * 0.6 + fk);
        float sz = (0.20 + 0.05 * fk) * (1.0 + 0.45 * u.d.x);
        CrystalHit hb = crystalHit(ro, rd, pos, Rb, float3(sz, sz * 1.5, sz));
        if (hb.t > 0.0 && hb.t < tNear) {
            tNear = hb.t;
            float3 l = normalize(-pos);
            float lam = saturate(dot(hb.n, l));
            float3 bc = cosPalette(0.55 + fk * 0.3 + seed, float3(0.55), float3(0.45), float3(1.0), float3(0.0, 0.33, 0.67));
            float fres = pow(1.0 - saturate(dot(hb.n, -rd)), 3.0);
            hitCol = bc * (0.10 + 0.9 * lam) * 0.8 + coreCol * pow(saturate(dot(reflect(rd, hb.n), l)), 24.0) + bc * fres * 0.5
                   + mix(bc, float3(1.0), 0.5) * hb.edge * (0.5 + 1.2 * u.d.z);
        }
    }
    col = tNear < 1e8 ? hitCol : col;
    // Lichtschein und Korona um den Kern: Strahlen in Bildschirmrichtung, jeder Winkel ein Band
    float tc2 = max(dot(-ro, rd), 0.0);
    float dmin = length(ro + rd * tc2);
    float behind = (tNear > tc2 || tNear > 1e8) ? 1.0 : 0.35;
    float xg = max(dmin - coreR, 0.0);
    col += coreCol * (exp(-xg * 4.0) * 0.45 + exp(-xg * 1.1) * 0.10) * (0.35 + 0.65 * u.b.x) * behind;
    float ca = atan2(sp.y, sp.x);
    float a01 = fract(ca / (2.0 * M_PI_F) + t * 0.01 + 1.0);
    float bv = bandAt(u, abs(a01 - 0.5) * 2.0);
    float rays = pow(0.5 + 0.5 * cos(ca * 36.0 + t * 0.4), 6.0) * 0.6 + 0.4;
    float coronaLen = coreR * (0.25 + 1.6 * bv);
    col += mix(coreCol, float3(1.0), 0.25) * rays * exp(-xg / max(coronaLen, 0.05) * 1.4) * smoothstep(0.0, 0.03, xg) * (0.25 + 0.75 * bv) * 0.55 * behind;

    // Ringe (durchscheinend, vor dem Treffer)
    for (int k = 0; k < 4; k++) {
        float fk = float(k);
        float3 nrm = float3(0.0, 1.0, 0.0);
        if (layout == 1) {
            nrm = rotX(t * (0.16 + 0.06 * fk) + fk * 1.1) * rotZ(fk * 0.8 + t * 0.09 * (fk - 1.5)) * nrm;
        } else {
            nrm = rotX(0.08 * fk + 0.05 * sin(t * 0.1 + fk)) * nrm;
        }
        float den = dot(rd, nrm);
        if (abs(den) < 1e-4) { continue; }
        float tr = -dot(ro, nrm) / den;
        if (tr <= 0.0 || tr > tNear) { continue; }
        float3 pnt = ro + rd * tr;
        float rr = length(pnt);
        float drive = k == 0 ? u.b.x : (k == 3 ? u.d.z : u.b.y);
        float ringR = 0.95 + fk * 0.58 + 0.16 * drive;
        float w = 0.08 + 0.04 * fk + 0.04 * drive;
        float x = (rr - ringR) / w;
        if (abs(x) > 1.0) { continue; }
        float stripe = bandAt(u, saturate(0.5 + x * 0.5) * 0.25 + fk * 0.25);
        float edge = smoothstep(1.0, 0.7, abs(x));
        float grain = 0.65 + 0.35 * hash21(floor(float2(atan2(pnt.z, pnt.x) * 60.0, rr * 40.0)));
        float3 rc = cosPalette(fk * 0.21 + seed + 0.1, float3(0.55, 0.5, 0.6), float3(0.4), float3(1.0), float3(0.1, 0.35, 0.6));
        // Grazing: flach gesehene Ringe nicht aufblähen
        float graze = smoothstep(0.02, 0.15, abs(den));
        col += rc * edge * grain * (0.10 + 0.9 * stripe) * 0.55 * graze;
    }
    // Funkeln auf der äußeren Bahn (Höhen)
    float den = dot(rd, float3(0.0, 1.0, 0.0));
    if (abs(den) > 1e-4) {
        float tp = -dot(ro, float3(0.0, 1.0, 0.0)) / den;
        if (tp > 0.0 && tp < tNear) {
            float3 pnt = ro + rd * tp;
            float a = atan2(pnt.z, pnt.x) + t * 0.25;
            float rr = length(pnt);
            float2 cell = float2(floor(a * 30.0), floor(rr * 6.0));
            float sp2 = step(0.80, hash21(cell + floor(t * 3.0)));
            float2 f = float2(fract(a * 30.0), fract(rr * 6.0)) - 0.5;
            col += float3(0.8, 0.9, 1.0) * sp2 * exp(-length(f) * 9.0) * smoothstep(2.9, 3.5, rr) * smoothstep(4.6, 3.9, rr) * u.d.z * 1.4;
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
    // Feedback: Bewegungsspuren der Monde und Ringe
    float3 trail = fbAt(prev, (uv - 0.5) * 0.998 + 0.5);
    float3 col = max(a, trail * (0.62 + 0.2 * u.c.z));
    return float4(col, 1.0);
}

// ================================================================ 5 · Prism Dimension
// Eine abstrakte Welt aus Licht und Glas: schwebende Kristalle (gestreckte Oktaeder, echte Schnittberechnung),
// die das Licht dahinter brechen – je Farbkanal etwas anders (Dispersion), mit Fresnel-Reflexen und leuchtenden
// Kanten. Lichtstrahlen fächern sich spektral auf, Splitter funkeln, Bass-Impulse senden eine prismatische
// Lichtwelle aus und dehnen die Kristalle; Mitten drehen und tragen sie, Höhen lassen Kanten glitzern; ruhige
// Passagen fließen, dichte Musik ordnet die Körper neu. Anordnung A: Kristallring. Anordnung B: ein großer Kristall
// mit Begleitern vor einem Kaleidoskop aus Licht. Im Feedback laufen die Farbkanäle verschieden schnell auseinander.

static float3 prismBackground(constant VisUniforms& u, float2 uv, float2 res, float seed, int layout) {
    float aspect = res.x / res.y;
    float2 p = (uv - 0.5) * float2(aspect, 1.0);
    float r0 = length(p);
    if (layout == 1) {
        // Kaleidoskop: sechsfache Spiegelung
        float a = atan2(p.y, p.x);
        float seg = M_PI_F / 3.0;
        a = abs(a - seg * floor(a / seg + 0.5));
        p = float2(cos(a), sin(a)) * r0;
    }
    float t = u.c.y;
    float3 col = mix(float3(0.010, 0.008, 0.030), float3(0.030, 0.012, 0.050), saturate(1.0 - r0));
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
    col += spec * rays * fall * (0.30 + 0.9 * u.b.w);
    // Weiche Lichtflächen (wandernde Ebenen aus Licht) – in ruhigen Passagen tragend
    float plane = fbm(p * 1.8 + float2(t * 0.05, -t * 0.03) + seed * 7.0, 4);
    col += spectral(plane * 0.8 + t * 0.015 + 0.3) * pow(plane, 3.0) * 0.6 * (0.55 + u.b.y);
    // Splitter (Höhen)
    float2 g = p * 14.0 + float2(t * 0.4, t * 0.25);
    float2 cell = floor(g);
    float2 f = fract(g) - 0.5;
    float rnd = lhash(cell + floor(t * 2.0) * 17.0);
    float shard = step(0.90, rnd) * smoothstep(0.18, 0.0, abs(f.x + f.y) + abs(f.x - f.y) * 0.3);
    col += spectral(rnd + t * 0.1) * shard * (0.08 + 1.2 * u.d.z);
    // Prismatische Lichtwelle vom letzten Bass-Impuls
    float age = u.e.y;
    float wave = r0 - age * 1.1;
    float3 wc = float3(exp(-abs(wave + 0.012) * 60.0), exp(-abs(wave) * 60.0), exp(-abs(wave - 0.012) * 60.0));
    col += mix(wc, wc * spectral(age + seed), 0.5) * exp(-age * 2.2) * (0.2 + u.d.x) * 0.7;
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
            float ang = fk / float(count) * 6.2831 + t * (0.12 + 0.14 * u.b.y);
            float rad = 1.9 + 0.25 * sin(t * 0.3 + fk) + 0.25 * u.d.x;
            center = float3(cos(ang) * rad * 1.2, sin(ang) * rad * 0.62, sin(ang) * 0.9);
            scale = float3(0.42, 0.95, 0.42) * (1.0 + 0.28 * u.d.x + 0.12 * band(u, k * 7));
        } else if (k == 0) {
            center = float3(0.0, 0.0, 0.0);
            scale = float3(1.0, 1.55, 1.0) * (0.85 + 0.20 * u.b.x + 0.14 * u.d.x);
        } else {
            float ang = fk * 1.57 + t * 0.28 * (seed > 0.5 ? 1.0 : -1.0);
            center = float3(cos(ang) * (2.6 + 0.3 * u.d.x), sin(ang * 1.3) * 1.2, sin(ang) * 1.4);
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
    // Glas: Brechung des Lichts dahinter (Hintergrund neu berechnet, keine Bildwiederholung im Glas), dazu das
    // vorige Bild je Farbkanal verschieden (Dispersion), Fresnel-Reflex, Kanten
    float3 n = bn;
    float cosI = saturate(dot(n, -rd));
    float fres = 0.05 + 0.95 * pow(1.0 - cosI, 5.0);
    float2 off = n.xy * (0.05 + 0.03 * u.d.x);
    float3 behind = prismBackground(u, uv + off * 1.3, res, seed, layout);
    float r = fbAt(prev, uv + off * 1.9).r;
    float g = fbAt(prev, uv + off * 2.3).g;
    float b = fbAt(prev, uv + off * 2.7).b;
    float3 refr = behind * 1.3 + float3(r, g, b) * 0.30;
    float3 inner = spectral(dot(n, float3(0.3, 0.6, 0.7)) * 1.5 + t * 0.03 + bid * 0.13 + seed);
    // Feuer im Glas: Spektralbänder, die über die Flächen wandern (Dispersion)
    float2 fuv = (uv + n.xy * 0.2) * float2(aspect, 1.0);
    float bands = pow(0.5 + 0.5 * sin(dot(fuv, float2(0.8, 0.6) + n.yz * 0.8) * 18.0 - t * 1.4 + bid), 6.0);
    float3 fire = spectral(dot(fuv, float2(0.6, -0.8)) * 1.2 + t * 0.05 + n.x) * bands;
    float3 col = refr * 0.85 + inner * (0.10 + 0.22 * u.b.w) * (0.4 + 0.6 * cosI) + fire * (0.22 + 0.55 * u.b.w);
    float3 l = normalize(float3(-0.5, 0.6, 0.6));
    float lam = saturate(dot(n, l));
    col += mix(inner, float3(1.0), 0.5) * lam * lam * 0.16;
    float specL = pow(saturate(dot(reflect(rd, n), l)), 40.0);
    col += float3(1.0) * specL * (0.55 + 0.6 * u.d.z);
    col = mix(col, spectral(cosI * 2.0 + t * 0.05) * 0.85 + 0.22, fres * 0.55);
    col += mix(float3(1.0), spectral(bid * 0.2 + t * 0.1), 0.35) * bedge * (0.55 + 1.1 * u.d.z);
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
    float z = 0.992 - 0.012 * u.c.x;
    float tr = fbAt(prev, float2(cr.x * z / aspect, cr.y * z) + 0.5).r;
    float tg = fbAt(prev, float2(cr.x * (z - 0.004) / aspect, cr.y * (z - 0.004)) + 0.5).g;
    float tb = fbAt(prev, float2(cr.x * (z - 0.008) / aspect, cr.y * (z - 0.008)) + 0.5).b;
    float3 trail = float3(tr, tg, tb) * (0.70 + 0.10 * u.c.z);
    float3 col = a + max(trail - a, 0.0) * 0.9;
    return float4(col, 1.0);
}
"""#
}
