#version 330 core
in vec2 vUV;
in float vAge;
out vec4 FragColor;
uniform sampler2D uOrbTexture;

void main() {
    // Pixel art with deliberately unlit colour, like the full-bright orb overlay.
    vec4 pixel = texture(uOrbTexture, vUV);
    if (pixel.a < .1) discard;
    float t = vAge * .5;
    vec3 tint = vec3((sin(t) + 1.0) * .5, 1.0, (sin(t + 4.1887903) + 1.0) * .1);
    FragColor = vec4(pixel.rgb * tint, pixel.a * (128.0 / 255.0));
}
