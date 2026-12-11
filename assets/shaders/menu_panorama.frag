#version 330 core
// The title screen needs a texture sample, not lighting or PBR.
layout (location = 0) out vec4 FragColor;
in vec2 vUV;
uniform sampler2D uPanorama;
void main() {
    FragColor = vec4(texture(uPanorama, vUV).rgb, 1.0);
}
