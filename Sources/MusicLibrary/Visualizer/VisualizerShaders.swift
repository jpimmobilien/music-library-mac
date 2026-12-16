// Music Visualizer (2.8) – Metal-Shader der fünf Themes. Die App wird mit `swift build` gebaut (ohne
// Metal-Übersetzung im Build), deshalb übersetzt `VisualizerRenderer` diesen Quelltext einmal zur Laufzeit
// (im Hintergrund, beim ersten Einschalten). Alle Themes zeichnen ein bildschirmfüllendes Dreieck; jede Fläche
// wird pro Bildpunkt berechnet – keine Geometrie, keine Texturen, keine Speicheranforderungen je Bild.
//
// Koordinaten: `uv` 0…1 (y nach oben), `px` in Pixeln. Werte aus `VisUniforms` (siehe `VisualizerUniforms`).

enum VisualizerShaderSource {
    static let functionNames = ["vis_spectrum_glass", "vis_liquid_waves", "vis_neon_pulse", "vis_orbital_sound", "vis_aurora_flow"]

    static let source = #"""
#include <metal_stdlib>
using namespace metal;

struct VisUniforms {
    float4 a;        // x: Breite, y: Höhe, z: Zeit, w: dunkel
    float4 b;        // Bass, Mitten, Höhen, Pegel
    float4 c;        // Impuls, Fluss, Energie, Bewegung
    float4 tint;     // Akzent rgb, w: Einblenden (0…1)
    float4 bands[12];
    float4 peaks[12];
};

struct VSOut {
    float4 position [[position]];
    float2 uv;
};

vertex VSOut vis_vertex(uint vid [[vertex_id]]) {
    float2 p = float2(float((vid << 1) & 2), float(vid & 2));
    VSOut o;
    o.position = float4(p * 2.0 - 1.0, 0.0, 1.0);
    o.uv = p;
    return o;
}

// ---------------------------------------------------------------- Hilfen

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

static float sdRoundBox(float2 p, float2 b, float r) {
    float2 q = abs(p) - b + r;
    return length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - r;
}

/// Abschluss: Einblenden aus dem Grundton, sanfte Tonkurve, Rauschen gegen Farbstufen.
static float4 finish(float3 col, float2 px, constant VisUniforms& u, float dark) {
    col = max(col, 0.0);
    // Weiche Begrenzung der Lichter (kein hartes Ausbrennen)
    col = col / (1.0 + max(col - 0.85, 0.0) * 0.9);
    float3 ground = mix(float3(0.955, 0.95, 0.975), float3(0.0, 0.0, 0.0), dark);
    col = mix(ground, col, clamp(u.tint.w, 0.0, 1.0));
    col += (hash21(px + fract(u.a.z) * 17.0) - 0.5) / 255.0;
    return float4(saturate(col), 1.0);
}

static float3 accent(constant VisUniforms& u) { return u.tint.rgb; }

/// Licht hinzufügen: im Dunkeln additiv (leuchtet), im Hellen als Farbauftrag – sonst verschwände es im hellen Grund.
static float3 addLight(float3 col, float3 c, float amount, float dark) {
    float3 lit = col + c * amount;
    float3 painted = mix(col, c, saturate(amount));
    return mix(painted, lit, dark);
}

// ---------------------------------------------------------------- 1 · Spectrum Glass
// Frequenzbalken aus Glas: durchscheinende Füllung mit Verlauf, Glanzkante, heller Rand, schwebende Spitzen,
// Spiegelung auf einer Glasfläche und ein wandernder Lichtschein. Bass hebt den Lichthof, Höhen die Glanzlichter.

static float3 glassColor(float x, constant VisUniforms& u) {
    float3 c0 = mix(float3(0.98, 0.43, 0.62), accent(u), 0.45);
    float3 c1 = float3(0.60, 0.47, 1.00);
    float3 c2 = float3(0.33, 0.78, 1.00);
    return x < 0.5 ? mix(c0, c1, x * 2.0) : mix(c1, c2, x * 2.0 - 1.0);
}

fragment float4 vis_spectrum_glass(VSOut in [[stage_in]], constant VisUniforms& u [[buffer(0)]]) {
    float2 res = u.a.xy;
    float2 uv = in.uv;
    float2 px = uv * res;
    float dark = u.a.w;
    float bass = u.b.x, high = u.b.z;
    float W = res.x, H = res.y;

    // Hintergrund: ruhiger Verlauf mit weichem Lichthof über der Grundlinie
    float3 col = mix(mix(float3(0.90, 0.89, 0.965), float3(0.975, 0.97, 0.99), uv.y),
                     mix(float3(0.012, 0.012, 0.03), float3(0.06, 0.055, 0.10), uv.y), dark);
    float2 gd = (uv - float2(0.5, 0.30)) * float2(W / H, 1.6);
    float halo = exp(-dot(gd, gd) * 2.6);
    col = addLight(col, mix(accent(u), float3(0.55, 0.45, 1.0), 0.35), halo * (0.07 + 0.20 * bass) * mix(0.8, 1.25, dark), dark);

    float left = W * 0.06;
    float span = W * 0.88;
    float sw = span / 48.0;
    float bw = sw * 0.62;
    float base = H * 0.30;
    float maxH = H * 0.60;

    bool mirrored = px.y < base;
    float py = mirrored ? base + (base - px.y) * 1.45 : px.y;
    float fade = mirrored ? 0.22 * saturate(1.0 - (base - px.y) / (H * 0.24)) : 1.0;

    int i0 = int(floor((px.x - left) / sw));
    float3 acc = float3(0.0);
    float accA = 0.0;
    float glow = 0.0;
    float sweep = smoothstep(0.10, 0.0, abs(fract(uv.x * 0.55 - uv.y * 0.22 - u.c.y * 0.045) - 0.5));
    for (int k = -1; k <= 1; k++) {
        int i = i0 + k;
        if (i < 0 || i > 47) { continue; }
        float v = band(u, i);
        float h = max(bw, maxH * (0.03 + 0.97 * v));
        float cx = left + (float(i) + 0.5) * sw;
        float d = sdRoundBox(float2(px.x, py) - float2(cx, base + h * 0.5), float2(bw * 0.5, h * 0.5), bw * 0.5);
        float inside = saturate(0.5 - d);
        float3 bc = glassColor(float(i) / 47.0, u);
        float t = saturate((py - base) / max(h, 1.0));
        // Glas: oben heller, unten satter; Glanzkante links; heller Rand innen
        float3 fill = mix(bc * mix(0.80, 0.70, dark), mix(bc, float3(1.0), mix(0.22, 0.50, dark)), t);
        float rim = saturate(1.0 - abs(d + 1.1) / 1.1);
        float spec = smoothstep(bw * 0.30, 0.0, abs(px.x - (cx - bw * 0.20))) * (0.30 + 0.35 * high);
        float a = inside * (mix(0.74, 0.60, dark) + rim * mix(0.26, 0.40, dark));
        float3 c3 = fill + (spec + sweep * 0.10) * mix(0.55, 1.0, dark) + rim * 0.45 * dark;
        // Hell: feine, etwas dunklere Glaskante statt eines hellen Randes
        c3 = mix(c3, bc * 0.55, rim * (1.0 - dark) * 0.55);
        acc = acc * (1.0 - a) + c3 * a;
        accA = accA + a * (1.0 - accA);
        glow += exp(-max(d, 0.0) / (bw * 1.3)) * (0.15 + 0.85 * v);
        // Spitzen: kleine schwebende Glaskappen
        if (!mirrored) {
            float pk = peakOf(u, i);
            float ph = base + max(bw, maxH * (0.03 + 0.97 * pk)) + bw * 0.95;
            float dc = sdRoundBox(px - float2(cx, ph), float2(bw * 0.5, max(bw * 0.15, 1.2)), max(bw * 0.15, 1.2));
            float ca = saturate(0.5 - dc) * smoothstep(0.03, 0.12, pk) * 0.85;
            acc = acc * (1.0 - ca) + mix(bc, float3(1.0), 0.65) * ca;
            accA = accA + ca * (1.0 - accA);
        }
    }
    float3 glowColor = glassColor(saturate((px.x - left) / span), u);
    col = addLight(col, glowColor, glow * (0.05 + 0.07 * bass) * (mirrored ? 0.5 : 1.0) * mix(0.55, 1.0, dark), dark);
    col = col * (1.0 - accA * fade) + acc * fade;
    // Glasfläche: feine Lichtkante auf der Grundlinie
    float baseLine = smoothstep(1.4, 0.0, abs(px.y - base)) * smoothstep(0.0, W * 0.04, px.x - left * 0.6) * smoothstep(0.0, W * 0.04, W - left * 0.6 - px.x);
    col = addLight(col, mix(glowColor, float3(1.0), 0.4 * dark), baseLine * mix(0.45, 0.22, dark), dark);
    return finish(col, px, u, dark);
}

// ---------------------------------------------------------------- 2 · Liquid Waves
// Fünf durchscheinende Wellen übereinander: hinten fein und von den Höhen bewegt, vorn breit und vom Bass getragen.
// Lichtkante an jeder Oberfläche, Glanzpunkte auf der vordersten Welle bei Höhen.

static float3 waveColor(float f, constant VisUniforms& u, float dark) {
    float3 deep = mix(float3(0.20, 0.42, 0.95), float3(0.10, 0.30, 0.85), dark);
    float3 teal = mix(float3(0.18, 0.76, 0.86), float3(0.10, 0.70, 0.80), dark);
    float3 violet = float3(0.56, 0.42, 0.98);
    float3 rose = mix(float3(0.98, 0.46, 0.66), accent(u), 0.5);
    if (f < 0.33) { return mix(violet, deep, f / 0.33); }
    if (f < 0.66) { return mix(deep, teal, (f - 0.33) / 0.33); }
    return mix(teal, rose, (f - 0.66) / 0.34);
}

fragment float4 vis_liquid_waves(VSOut in [[stage_in]], constant VisUniforms& u [[buffer(0)]]) {
    float2 res = u.a.xy;
    float2 uv = in.uv;
    float2 px = uv * res;
    float dark = u.a.w;
    float bass = u.b.x, mid = u.b.y, high = u.b.z;
    float flow = u.c.y;
    float motion = u.c.w;

    float3 col = mix(mix(float3(0.86, 0.93, 0.98), float3(0.985, 0.985, 0.995), uv.y),
                     mix(float3(0.0, 0.02, 0.05), float3(0.03, 0.05, 0.11), uv.y), dark);
    // Lichtschein von oben
    float2 ld = (uv - float2(0.5, 1.05)) * float2(res.x / res.y, 1.0);
    col += float3(0.55, 0.75, 1.0) * exp(-dot(ld, ld) * 1.6) * mix(0.10, 0.16, dark);

    float aa = 1.6 / res.y;
    for (int k = 0; k < 5; k++) {
        float f = float(k) / 4.0;              // 0 hinten … 1 vorn
        float baseY = 0.66 - 0.115 * float(k);
        float freq = mix(3.2, 1.15, f);
        float speed = mix(0.42, 0.20, f);
        float drive = mix(high * 0.9 + mid * 0.3, bass, f);
        float amp = (0.022 + 0.06 * drive + 0.012 * mid) * mix(0.75, 1.0, motion);
        float x = uv.x * (res.x / res.y) * 0.62;
        float ph = flow * speed * 6.2831;
        float y = baseY
            + amp * sin(x * freq * 6.2831 + ph + float(k) * 1.7)
            + amp * 0.55 * sin(x * freq * 2.37 * 6.2831 - ph * 1.31 + float(k) * 0.6)
            + 0.07 * (bandAt(u, mix(uv.x, 1.0 - uv.x, f * 0.6) * 0.9 + 0.04) - 0.35) * mix(0.55, 1.0, f) * motion
            + 0.010 * (vnoise(float2(x * 7.0 + flow * 0.8, float(k) * 3.1)) - 0.5);
        float d = uv.y - y;
        float inside = smoothstep(aa, -aa, d);
        float depth = saturate(-d / 0.42);
        float3 wc = waveColor(f, u, dark);
        float3 body = mix(mix(wc, float3(1.0), mix(0.32, 0.10, dark)), wc * mix(0.80, 0.55, dark), depth);
        float alpha = inside * mix(0.34, 0.58, f) * (1.0 - 0.30 * depth) * mix(0.95, 1.0, dark);
        col = mix(col, body, alpha);
        // Lichtkante an der Oberfläche
        float rim = exp(-abs(d) * res.y / 2.4) * smoothstep(0.0, 0.02, -d + 0.02);
        col = addLight(col, mix(mix(wc, float3(1.0), 0.35), mix(float3(1.0), wc, 0.35), dark), rim * mix(0.30, 0.42, dark) * (0.45 + 0.55 * mix(high, bass, f)), dark);
        // Unter der Oberfläche: leichtes, wanderndes Lichtspiel (Kaustik)
        float caustic = vnoise(float2(px.x / 46.0 + flow * 0.3 * (1.0 + f), px.y / 30.0 - flow * 0.2));
        col += inside * smoothstep(0.62, 0.95, caustic) * 0.05 * (1.0 - depth) * mix(0.8, 1.2, dark);
        // Glanzpunkte (Höhen) auf der vordersten Welle
        if (k == 4) {
            float cell = floor(px.x / 14.0);
            float rnd = hash21(float2(cell, floor(flow * 3.0)));
            float spark = step(0.80, rnd) * exp(-abs(d) * res.y / 3.0) * smoothstep(0.15, 0.8, high);
            col += spark * float3(1.0) * 0.55;
        }
    }
    return finish(col, px, u, dark);
}

// ---------------------------------------------------------------- 3 · Neon Pulse
// Dunkler, ruhiger Grund mit feinen geometrischen Linien. In der Mitte ein Ring, der mit dem Bass pulsiert, darum
// das Spektrum als geschlossene Leuchtlinie; ein langsam drehendes Sechseck (Mitten) und bei Bass-Impulsen ein
// Ring, der sich weich nach außen löst. Farben wandern langsam (Magenta → Violett → Cyan).

static float3 neonHue(float h) {
    float3 a = float3(1.00, 0.28, 0.72);
    float3 b = float3(0.58, 0.36, 1.00);
    float3 c = float3(0.20, 0.86, 1.00);
    h = fract(h);
    if (h < 0.3333) { return mix(a, b, h * 3.0); }
    if (h < 0.6666) { return mix(b, c, (h - 0.3333) * 3.0); }
    return mix(c, a, (h - 0.6666) * 3.0);
}

static float neonLine(float d, float width) {
    return smoothstep(width, 0.0, d) + exp(-d / (width * 5.0)) * 0.30 + exp(-d / (width * 18.0)) * 0.10;
}

static float sdHexagon(float2 p, float r) {
    const float3 k = float3(-0.866025404, 0.5, 0.577350269);
    p = abs(p);
    p -= 2.0 * min(dot(k.xy, p), 0.0) * k.xy;
    p -= float2(clamp(p.x, -k.z * r, k.z * r), r);
    return length(p) * sign(p.y);
}

fragment float4 vis_neon_pulse(VSOut in [[stage_in]], constant VisUniforms& u [[buffer(0)]]) {
    float2 res = u.a.xy;
    float2 uv = in.uv;
    float2 px = uv * res;
    float bass = u.b.x, mid = u.b.y, high = u.b.z;
    float beat = u.c.x * u.c.w;
    float flow = u.c.y;
    float m = min(res.x, res.y);
    float2 p = (px - res * 0.5);
    float r = length(p);
    float ang = atan2(p.y, p.x);
    float lw = max(1.15, m / 520.0);

    // Grund: tiefes Blauschwarz mit weicher Vignette und feinen Kreisen
    float3 col = mix(float3(0.016, 0.014, 0.035), float3(0.04, 0.03, 0.075), exp(-r * r / (m * m * 0.35)));
    float guides = smoothstep(1.0, 0.0, abs(fract(r / (m * 0.11)) - 0.5) * m * 0.11 - 0.0);
    col += float3(0.25, 0.2, 0.5) * guides * 0.025 * smoothstep(m * 0.75, m * 0.2, r);

    float hue = flow * 0.035 + 0.15 * u.c.z;
    float3 c1 = neonHue(hue);
    float3 c2 = neonHue(hue + 0.33);
    float3 c3 = neonHue(hue + 0.62);

    // Kernring (Bass)
    float r0 = m * (0.17 + 0.035 * bass + 0.025 * beat);
    float dRing = abs(r - r0);
    col += c1 * neonLine(dRing, lw * 1.2) * (0.55 + 0.45 * bass);
    col += c1 * exp(-r / (r0 * 0.9)) * 0.10 * (0.4 + bass);

    // Spektrum als geschlossene Linie (gespiegelt: unten Bass, oben Höhen)
    float s = abs(ang) / 3.14159265;          // 0 rechts … 1 links, oben und unten gleich
    float v = (bandAt(u, 1.0 - s) * 2.0 + bandAt(u, 1.0 - s - 0.025) + bandAt(u, 1.0 - s + 0.025)) * 0.25;
    float rs = r0 * (1.28 + 0.85 * v);
    float dSpec = abs(r - rs);
    col += c2 * neonLine(dSpec, lw) * (0.35 + 0.65 * v);
    // Füllung zwischen Ring und Spektrumlinie – sehr zart
    float between = smoothstep(r0, r0 + 2.0, r) * smoothstep(rs + 1.0, rs - 1.0, r);
    col += c2 * between * 0.035 * (0.5 + v);

    // Sechseck (Mitten), dreht langsam
    float rot = flow * 0.12;
    float2 q = float2(cos(rot) * p.x - sin(rot) * p.y, sin(rot) * p.x + cos(rot) * p.y);
    float hexR = m * (0.36 + 0.05 * mid);
    float dHex = abs(sdHexagon(q, hexR));
    col += c3 * neonLine(dHex, lw * 0.9) * (0.18 + 0.45 * mid);

    // Impulsring: löst sich nach außen und verblasst
    float grow = 1.0 - u.c.x;
    float rb = r0 * (1.15 + 1.9 * grow);
    col += mix(c1, float3(1.0), 0.25) * neonLine(abs(r - rb), lw * 0.9) * beat * 0.75;

    // Feine Lichtpunkte auf einem äußeren Kreis (Höhen)
    float ro = m * 0.47;
    float seg = floor((ang + 3.14159265) / 6.2831853 * 96.0);
    float twinkle = hash21(float2(seg, floor(flow * 4.0)));
    float dot1 = exp(-length(float2(r - ro, (fract((ang + 3.14159265) / 6.2831853 * 96.0) - 0.5) * ro * 0.065)) / (lw * 1.6));
    col += c3 * dot1 * step(0.55, twinkle) * (0.15 + 0.85 * high) * 0.9;

    // Leichte Lichtstreuung um die Mitte
    col += c1 * 0.04 * u.b.w * exp(-r * r / (m * m * 0.08));
    return finish(col, px, u, 1.0);
}

// ---------------------------------------------------------------- 4 · Orbital Sound
// Ein leuchtender Kern (Bass), geneigte Umlaufbahnen und Monde (Mitten bewegen und vergrößern sie), feine Teilchen
// auf der äußeren Bahn (Höhen). Monde hinter dem Kern sind gedämpft – das gibt Tiefe.

static float3 orbitColor(int k, constant VisUniforms& u) {
    if (k == 0) { return mix(float3(0.99, 0.55, 0.70), accent(u), 0.5); }
    if (k == 1) { return float3(0.62, 0.52, 1.00); }
    if (k == 2) { return float3(0.36, 0.78, 1.00); }
    return float3(0.55, 0.95, 0.90);
}

fragment float4 vis_orbital_sound(VSOut in [[stage_in]], constant VisUniforms& u [[buffer(0)]]) {
    float2 res = u.a.xy;
    float2 uv = in.uv;
    float2 px = uv * res;
    float dark = u.a.w;
    float bass = u.b.x, mid = u.b.y, high = u.b.z;
    float flow = u.c.y;
    float m = min(res.x, res.y);
    float2 p = (px - res * 0.5) / m;          // Mitte 0, kurze Seite = 1

    // Raum: Verlauf, im Dunkeln mit feinen Sternen
    float3 col = mix(mix(float3(0.86, 0.88, 0.96), float3(0.97, 0.965, 0.99), uv.y),
                     mix(float3(0.005, 0.008, 0.03), float3(0.03, 0.03, 0.08), uv.y), dark);
    float2 sc = floor(px / 3.0);
    float star = step(0.9965, hash21(sc)) * (0.5 + 0.5 * sin(u.a.z * 1.3 + hash21(sc + 3.0) * 30.0));
    col += star * 0.55 * dark;

    // Leichte Neigung des Systems (wiegt sich langsam)
    float tilt = 0.36 + 0.04 * sin(flow * 0.11);
    float lw = max(1.1, m / 600.0) / m;

    // Kern
    float coreR = 0.085 + 0.030 * bass + 0.012 * u.c.x * u.c.w;
    float rc = length(p);
    float3 coreCol = mix(mix(float3(1.0, 0.62, 0.74), accent(u), 0.5), float3(1.0, 0.92, 0.85), 0.25);
    float halo = exp(-max(rc - coreR, 0.0) / (0.05 + 0.06 * bass));
    col = addLight(col, coreCol * mix(0.92, 1.0, dark), halo * mix(0.42, 0.55, dark) * (0.5 + 0.7 * bass), dark);

    // Bahnen (Ellipsen) und Monde; hinten liegende Monde vor dem Kern zeichnen
    float3 front = float3(0.0);
    float frontA = 0.0;
    for (int k = 0; k < 4; k++) {
        float rk = 0.17 + 0.095 * float(k);
        float drive = k == 0 ? bass : (k == 3 ? high : mid);
        float3 oc = orbitColor(k, u);
        float2 e = float2(p.x, p.y / tilt);
        float de = abs(length(e) - rk) * tilt;
        float ring = smoothstep(lw * 1.6, 0.0, de) * 0.55 + exp(-de / (lw * 6.0)) * 0.18;
        col = addLight(col, oc * mix(0.62, 1.0, dark), ring * (0.25 + 0.65 * drive) * mix(1.7, 1.0, dark), dark);
        // Monde: Winkel wandert mit dem Fluss, Größe mit der Lautheit des Bereichs
        for (int j = 0; j < 2; j++) {
            float speed = (0.32 - 0.05 * float(k)) * (j == 0 ? 1.0 : 0.63);
            float a0 = flow * speed + float(k) * 1.9 + float(j) * 3.14159;
            float2 mp = float2(cos(a0) * rk, sin(a0) * rk * tilt);
            float behind = sin(a0) > 0.0 ? 1.0 : 0.0;   // obere Hälfte liegt hinten
            float size = (0.014 + 0.012 * float(3 - k) * 0.4) * (0.75 + 0.9 * drive) * (behind > 0.5 ? 0.85 : 1.1);
            float dm = length(p - mp);
            float body = smoothstep(size, size - lw * 1.5, dm);
            float glowM = exp(-max(dm - size, 0.0) / (size * 1.6)) * 0.45;
            // Kugel: Licht von links oben
            float2 n2 = (p - mp) / max(size, 1e-4);
            float shade = saturate(0.55 + 0.45 * dot(normalize(float3(n2, sqrt(saturate(1.0 - dot(n2, n2))))), normalize(float3(-0.5, 0.6, 0.6))));
            float3 mc = mix(oc * 0.55, mix(oc, float3(1.0), 0.55), shade);
            if (behind > 0.5) {
                col = mix(col, mc * 0.8, body * 0.75);
                col = addLight(col, oc, glowM * 0.5, dark);
            } else {
                front = front * (1.0 - body) + mc * body;
                frontA = frontA + body * (1.0 - frontA);
                front += oc * glowM * 0.7;
            }
        }
    }

    // Kern (Glaskugel mit Glanzlicht) über den hinteren Monden
    float coreBody = smoothstep(coreR, coreR - lw * 1.5, rc);
    float2 cn = p / coreR;
    float3 n3 = float3(cn, sqrt(saturate(1.0 - dot(cn, cn))));
    float lit = saturate(dot(n3, normalize(float3(-0.45, 0.55, 0.7))));
    float3 sphere = mix(coreCol * 0.65, coreCol * 1.15, lit) + pow(lit, 24.0) * 0.8;
    col = mix(col, sphere, coreBody);

    // Vordere Monde
    col = col * (1.0 - frontA) + front;

    // Teilchen auf der äußeren Bahn (Höhen)
    float ang = atan2(p.y / tilt, p.x);
    float slot = floor((ang + 3.14159265) / 6.2831853 * 64.0 + flow * 0.8);
    float tw = hash21(float2(slot, floor(flow * 2.0)));
    float rOut = 0.17 + 0.095 * 3.0 + 0.045;
    float2 e2 = float2(p.x, p.y / tilt);
    float dOut = abs(length(e2) - rOut) * tilt;
    float sx = fract((ang + 3.14159265) / 6.2831853 * 64.0 + flow * 0.8) - 0.5;
    float particle = exp(-length(float2(sx * 0.10, dOut)) / (lw * 1.8));
    col = addLight(col, mix(float3(0.30, 0.55, 0.95), float3(0.8, 0.95, 1.0), dark), particle * step(0.6, tw) * smoothstep(0.08, 0.7, high) * 0.8, dark);

    return finish(col, px, u, dark);
}

// ---------------------------------------------------------------- 5 · Aurora Flow
// Polarlicht: drei Vorhänge aus fließendem Licht, oben in Violett, unten in Grün-Türkis auslaufend. Der Pegel
// bestimmt die Helligkeit, die Mitten das Ziehen der Vorhänge, die Höhen ein feines Flimmern der Strahlen.
// Bewusst ruhig – für langes Zuhören.

fragment float4 vis_aurora_flow(VSOut in [[stage_in]], constant VisUniforms& u [[buffer(0)]]) {
    float2 res = u.a.xy;
    float2 uv = in.uv;
    float2 px = uv * res;
    float dark = u.a.w;
    float level = u.b.w, mid = u.b.y, high = u.b.z, bass = u.b.x;
    float flow = u.c.y;
    float aspect = res.x / res.y;
    float x = uv.x * aspect;

    // Himmel: nachts tiefblau mit Sternen; hell ein klarer Morgenhimmel (oben Blau-Violett, am Horizont Pfirsich)
    float3 col = mix(mix(float3(0.98, 0.88, 0.84), float3(0.62, 0.70, 0.90), smoothstep(0.10, 1.0, uv.y)),
                     mix(float3(0.02, 0.04, 0.07), float3(0.004, 0.008, 0.03), uv.y), dark);
    float2 sc = floor(px / 2.5);
    col += step(0.9975, hash21(sc)) * smoothstep(0.35, 0.9, uv.y) * 0.5 * dark;

    float3 green = mix(float3(0.02, 0.52, 0.40), float3(0.18, 0.95, 0.62), dark);
    float3 teal = mix(float3(0.02, 0.42, 0.66), float3(0.15, 0.80, 0.85), dark);
    float3 violet = mix(float3(0.40, 0.22, 0.80), float3(0.58, 0.38, 1.0), dark);
    float3 rose = mix(mix(float3(0.88, 0.32, 0.58), accent(u), 0.35), mix(float3(0.98, 0.45, 0.72), accent(u), 0.4), dark);

    float intensity = 0.40 + 0.90 * level;
    for (int k = 0; k < 3; k++) {
        float fk = float(k);
        float slow = flow * (0.040 + 0.018 * fk);
        // Verlauf des Vorhangs (Mitte) – organisch geschwungen
        float yc = 0.46 + 0.11 * fk
            + 0.13 * (fbm(float2(x * 0.55 + slow + fk * 4.1, fk * 2.3), 3) - 0.5)
            + 0.05 * sin(x * 1.3 + slow * 2.0 + fk);
        float dy = uv.y - yc;
        // Nach unten klare Kante, nach oben weiches Ausklingen
        float shape = dy < 0.0 ? exp(-dy * dy / (0.0030 + 0.002 * bass)) : exp(-dy / (0.17 + 0.10 * mid + 0.04 * fk));
        // Strahlen: senkrechte Struktur, wandert mit den Mitten; feine Fäden flimmern mit den Höhen
        float rays = fbm(float2(x * (6.0 + 2.0 * fk) + slow * 3.0 * (1.0 + mid), uv.y * 0.6 + slow * 0.6), 3);
        rays = 0.40 + 0.80 * smoothstep(0.30, 0.85, rays);
        float strands = vnoise(float2(x * 34.0 + fk * 11.0 + slow * 4.0, uv.y * 1.5));
        rays *= 0.78 + 0.32 * strands + 0.25 * high * (vnoise(float2(x * 40.0, flow * 6.0 + fk)) - 0.5);
        float glow = shape * rays * intensity * (0.58 - 0.12 * fk);
        // Farbe: unten Grün/Türkis, nach oben Violett, Rosé an den Spitzen
        float hgt = saturate(dy / 0.35);
        float3 cc = mix(mix(green, teal, fk * 0.5), violet, smoothstep(0.0, 0.7, hgt));
        cc = mix(cc, rose, smoothstep(0.6, 1.0, hgt) * 0.6);
        // Dunkel leuchtend (additiv), hell als satter Farbauftrag
        col = mix(mix(col, cc, saturate(glow * 1.35)), col + cc * glow * 0.9, dark);
    }
    // Horizontlicht
    col = addLight(col, mix(teal, green, 0.5), exp(-max(uv.y - 0.16, 0.0) / 0.10) * (0.05 + 0.10 * level) * mix(0.35, 1.0, dark), dark);
    // Ferne Hügel als ruhige Silhouette (gibt dem Bild Halt)
    float hill = 0.10 + 0.07 * fbm(float2(x * 1.1 + 3.0, 1.7), 3) + 0.025 * sin(x * 2.3 + 1.0);
    float ground = smoothstep(hill + 1.5 / res.y, hill - 1.5 / res.y, uv.y);
    float3 groundCol = mix(float3(0.42, 0.46, 0.62), float3(0.006, 0.012, 0.025), dark);
    // Leichter Schimmer des Polarlichts auf dem Boden
    groundCol += mix(teal, green, 0.5) * (0.04 + 0.05 * level) * dark * smoothstep(hill - 0.08, hill, uv.y);
    col = mix(col, groundCol, ground);
    return finish(col, px, u, dark);
}
"""#
}
