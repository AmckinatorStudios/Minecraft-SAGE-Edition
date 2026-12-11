#version 330 core
layout(location = 0) out vec4 FragColor;
in vec2 vUV;
uniform sampler2D uTex; // linear
uniform float uAlpha;

const float DISC = 0.195;

vec3 phaseTexel(ivec2 p, ivec2 lo, ivec2 hi) {
    vec4 c = texelFetch(uTex, clamp(p, lo, hi), 0);
    return c.rgb * c.a;
}

vec3 glowTexel(ivec2 p, ivec2 lo, ivec2 hi) {
    // Keep bright disc pixels out of the glow interpolation.
    return min(phaseTexel(p, lo, hi), vec3(0.059, 0.088, 0.15));
}

void main() {
    ivec2 size = textureSize(uTex, 0);
    ivec2 tile = size / ivec2(4, 2);
    vec2 p = clamp(vUV * vec2(size), vec2(0.0), vec2(size) - 0.001);
    ivec2 lo = ivec2(p) / tile * tile;
    ivec2 hi = lo + tile - 1;
    vec3 disc = phaseTexel(ivec2(p), lo, hi);
    if (max(disc.r, max(disc.g, disc.b)) > DISC) {
        FragColor = vec4(disc * uAlpha, 1.0);
        return;
    }

    // Interpolate only the baked halo, and only within this phase tile.
    vec2 q = p - 0.5;
    ivec2 i = ivec2(floor(q));
    vec2 f = fract(q);
    vec3 low = mix(glowTexel(i, lo, hi), glowTexel(i + ivec2(1, 0), lo, hi), f.x);
    vec3 high = mix(glowTexel(i + ivec2(0, 1), lo, hi), glowTexel(i + ivec2(1, 1), lo, hi), f.x);
    FragColor = vec4(mix(low, high, f.y) * (0.32 * uAlpha), 1.0);
}