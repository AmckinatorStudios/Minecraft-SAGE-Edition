#version 330 core
layout (location = 0) in vec2 aCorner;
layout (location = 1) in vec4 iColumn; // center X/Z, roof height, snow flag
layout (location = 2) in vec2 iLight;
uniform mat4 uView;
uniform mat4 uProjection;
uniform vec3 uEye;
uniform float uRainTime;
out vec2 vUV;
out vec2 vLight;
out vec3 vWorld;
flat out float vRadial;
flat out float vClearance;
flat out float vRoof;
flat out int vSnow;

uint scramble(uint n) {
    n ^= n >> 16;
    n *= 2246822519u;
    n ^= n >> 13;
    n *= 3266489917u;
    return n ^ (n >> 16);
}
float unit(uint n) { return float(n & 65535u) / 65536.0; }

void main() {
    vec2 center = iColumn.xy;
    ivec2 cell = ivec2(floor(center));
    uint key = uint(cell.x) * 1597334677u ^ uint(cell.y) * 3812015801u;
    uint h = key;
    h ^= h >> 16;
    h *= 2246822519u;
    h ^= h >> 13;
    float top = aCorner.y;
    vSnow = int(iColumn.w);
    vRoof = iColumn.z;
    vLight = iLight;
    if (vSnow != 0) {
        // One independently positioned flake per voxel column, not a snow
        // texture on a vertical strip. Everything stays in the same draw.
        vec2 jitter = vec2(unit(scramble(key+0x93e3u)),unit(scramble(key+0x82a1u))) - 0.5;
        float phase = unit(scramble(key+0x1129u));
        const float span = 22.0;
        const float tau = 6.28318530718;
        float cycle = uRainTime / 256.0;
        float speed = 7.0 + float(scramble(key+0x743bu) % 9u);
        // This wraps outside the visible envelope, including at the time
        // uniform's own wrap. The camera only picks which copy to show.
        float cap = uEye.y + span * 0.5;
        float y = cap - mod(cap - phase * span + cycle * speed * span, span);
        float wave = tau * (phase + cycle * (19.0 + float(h & 3u)));
        vec2 xz = center + jitter * 0.63 + 0.13 * vec2(sin(wave), cos(wave + phase * tau));
        vec3 base = vec3(xz.x,y,xz.y);
        float size = mix(0.034, 0.084, unit(scramble(key+0xb56du)));
        vec3 right = vec3(uView[0][0],uView[1][0],uView[2][0]);
        vec3 up = vec3(uView[0][1],uView[1][1],uView[2][1]);
        vUV = vec2(aCorner.x,top);
        vWorld = base + size * (right*(vUV.x-.5) + up*(vUV.y-.5));
        vRadial = length(xz-uEye.xz);
        vClearance = min(y-vRoof,10.0-abs(y-uEye.y));
    } else {
        vec2 delta = center-uEye.xz;
        vRadial = length(delta);
        vec2 side = vec2(-delta.y,delta.x) / max(vRadial,0.001);
        float low = max(uEye.y-10.0,vRoof), high = uEye.y+10.0;
        vec2 horizontal = center+side*(aCorner.x-.5);
        float y = mix(min(low,high),high,top);
        vWorld = vec3(horizontal.x,y,horizontal.y);
        vUV = vec2(aCorner.x, -y*.25 - uRainTime*(480.0+float((h>>10)&159u))/256.0 + float(h&1023u)/1024.0);
        vClearance = high-low;
    }
    if (vRadial >= 10.0 || vClearance <= 0.0) gl_Position = vec4(2.0,2.0,2.0,1.0);
    else gl_Position = uProjection*uView*vec4(vWorld,1.0);
}
