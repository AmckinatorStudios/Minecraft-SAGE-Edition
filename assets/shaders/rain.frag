#version 330 core
in vec2 vUV;
in vec2 vLight;
in vec3 vWorld;
flat in float vRadial;
flat in float vClearance;
flat in float vRoof;
flat in int vSnow;
uniform vec3 uEye;
uniform float uRainStrength;
uniform sampler2D uRain;
uniform sampler2D uLightCells;
out vec4 FragColor;

void main() {
    if (vClearance <= 0.0 || vRadial >= 10.0) discard;
    vec4 flake;
    if (vSnow != 0) {
        if (vWorld.y < vRoof) discard;
        ivec2 pixel = abs(ivec2(clamp(floor(vUV*3.0),0.0,2.0))-ivec2(1));
        if (pixel.x+pixel.y>1) discard;
        flake = vec4(vec3(0.92,0.95,1.0), pixel.x+pixel.y==0 ? 1.0 : 0.76);
    } else {
        vec2 uv = vec2(clamp(vUV.x,0.0,0.99999),fract(vUV.y));
        flake = texelFetch(uRain,ivec2(uv*vec2(textureSize(uRain,0))),0);
        if (flake.a <= 0.1) discard;
    }
    float edgeFade=1.0-smoothstep(8.0,10.0,vRadial);
    float nearFade=vSnow!=0 ? smoothstep(0.45,1.5,length(vWorld-uEye)) : smoothstep(0.1,0.9,vRadial);
    float yFade=1.0-smoothstep(8.5,10.0,abs(vWorld.y-uEye.y));
    float radial=vRadial/10.0;
    float opacity=vSnow!=0 ? 0.72-0.21*radial*radial : 1.0-0.5*radial*radial;
    vec2 levels=vSnow!=0 ? mix(vLight,vec2(15.0),0.23) : vLight;
    vec3 light=textureLod(uLightCells,(levels.yx+0.5)/16.0,0.0).rgb;
    float alpha=flake.a*uRainStrength*opacity*edgeFade*nearFade*yFade;
    if (vSnow!=0) alpha*=smoothstep(0.0,0.38,vWorld.y-vRoof);
    FragColor=vec4(flake.rgb*(0.1+0.9*light),alpha);
}
