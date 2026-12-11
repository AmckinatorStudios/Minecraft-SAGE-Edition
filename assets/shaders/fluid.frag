#version 330 core
layout(location=0) out vec4 FragColor;
in vec2 vUV;
in vec2 vLight;
in vec3 vWorld;
flat in vec3 vNormal;
flat in int vFlow;
flat in int vBiome;
in float vAlpha;
uniform sampler2D uStill;
uniform sampler2D uFlow;
uniform sampler2D uLightCells;
uniform float uTime;
uniform vec3 uViewPos;
uniform float uOpacity;
uniform vec3 uFogColor;
uniform float uFogStart;
uniform float uFogEnd;

vec4 frameTexel(sampler2D sprites, vec2 localUV, int frame, int side, int lod) {
    int size=max(1,side>>lod);
    ivec2 xy=ivec2(clamp(localUV,vec2(0.0),vec2(0.99999))*float(size));
    // Source PNG is top-to-bottom, Sage flips PNG rows for world textures.
    xy.y+=size*(31-frame);
    return texelFetch(sprites,xy,lod);
}

void main() {
    // Fixed data copied from the 1.7.10 *.mcmeta: 32 consecutive frames,
    // still = 2 game ticks each, flowing = 1. No mesh/update/upload per frame.
    int tick=int(floor(mod(uTime,3.2)*20.0));
    float sidePx=vFlow==0 ? 16.0 : 32.0;
    vec2 uvPx=vUV*sidePx;
    float footprint=max(length(dFdx(uvPx)),length(dFdy(uvPx)));
    // Each frame is power-of-two aligned in the strip. Stop at one texel
    // per frame so a downsample cannot mix neighboring animation frames.
    int lod=int(clamp(floor(log2(max(1.0,footprint))+.5),0.0,vFlow==0 ? 4.0 : 5.0));
    vec4 texel=vFlow==0 ? frameTexel(uStill,vUV,tick/2,16,lod)
                        : frameTexel(uFlow,vUV,tick%32,32,lod);
    float shade=vNormal.y>0.5 ? 1.0 : vNormal.y<-.5 ? .5 : abs(vNormal.z)>.5 ? .8 : .6;
    vec3 tint=vBiome==1 ? vec3(.745,1.0,.423) : vec3(1.0);
    vec3 lm=textureLod(uLightCells,(vLight.yx+.5)/16.0,0.0).rgb;
    vec3 color=texel.rgb*tint*lm*pow(shade,2.2);
    float dist=length(vWorld-uViewPos);
    float fog=clamp((dist-uFogStart)/max(uFogEnd-uFogStart,.001),0.0,1.0);
    color=mix(color,uFogColor,fog);
    // Fade alpha in fog as well as color to avoid distant stacking seams.
    float alpha = texel.a*uOpacity*vAlpha*mix(1.0,.35,fog);
    FragColor=vec4(color,alpha);
}
