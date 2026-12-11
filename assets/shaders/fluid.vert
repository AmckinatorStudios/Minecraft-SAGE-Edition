#version 330 core
layout (location=0) in vec3 aPos;
layout (location=1) in vec3 aNormal;
layout (location=2) in vec2 aUV;
layout (location=11) in vec2 aUV2;
layout (location=4) in vec4 iM0;
layout (location=5) in vec4 iM1;
layout (location=6) in vec4 iM2;
layout (location=7) in vec4 iM3;
layout (location=12) in float iAlpha;
uniform mat4 uView;
uniform mat4 uProjection;
out vec2 vUV;
out vec2 vLight;
out vec3 vWorld;
flat out vec3 vNormal;
flat out int vFlow;
flat out int vBiome;
out float vAlpha;
void main() {
    vec4 p=mat4(iM0,iM1,iM2,iM3)*vec4(aPos,1.0);
    vFlow=int(floor(aUV.x/4.0));
    vBiome=int(floor(aUV2.x/16.0));
    vUV=vec2(aUV.x-4.0*float(vFlow),aUV.y);
    vLight=aUV2-vec2(16.0*float(vBiome),0.0);
    vWorld=p.xyz;
    vNormal=aNormal;
    vAlpha=iAlpha;
    gl_Position=uProjection*uView*p;
}
