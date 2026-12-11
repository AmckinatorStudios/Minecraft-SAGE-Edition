#version 330 core
layout(location=0) in vec3 aPos;
layout(location=1) in vec3 aStep;
layout(location=2) in vec2 aUV;
layout(location=11) in vec2 aData;

uniform mat4 uView;
uniform mat4 uProjection;
uniform vec3 uOrbTarget;
uniform float uOrbFraction;

out vec2 vUV;
out float vAge;

void main() {
    int code = int(aData.y);
    int corner = code & 3;
    float flight = float(code >> 2);
    vec2 offset = vec2((corner == 1 || corner == 2) ? .15 : -.15, corner >= 2 ? .15 : -.15);
    vec3 p = aPos - vec3(offset, 0.0);
    p += aStep * uOrbFraction;
    if (flight >= 1.0) {
        float t = clamp((flight - 1.0 + uOrbFraction) / 3.0, 0.0, 1.0);
        p = mix(p, uOrbTarget, t * t);
    }
    vec4 center = uView * vec4(p, 1.0);
    gl_Position = uProjection * (center + vec4(offset, 0.0, 0.0));
    vUV = aUV;
    vAge = aData.x + uOrbFraction;
}
