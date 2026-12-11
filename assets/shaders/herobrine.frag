#version 330 core
// Освещение Minecraft 1.7.10 без теней движка: цвет поверхности =
// текстура × оттенок вершины × световая карта (lightmap.lua) по уровням
// неба и блоков. Оттенок вершины — сторона грани (верх 1, низ 0.5, X 0.6,
// Z 0.8) × затенение угла (длина нормали, mesher.lua). День и ночь, мерцание
// факелов, погода — только в световой карте: меш не пересобирается.
layout (location = 0) out vec4 FragColor;

in vec2 vUV;
in vec2 vLight;
in vec3 vNormal;
in vec3 vWorld;
in vec3 vTint;
in float vAlpha;
flat in vec3 vBiomeTint;
flat in int vBiomeMode;

uniform sampler2D uAtlas;    // Атлас граней
uniform sampler2D uLightCells; // Световая карта
uniform vec3 uViewPos;
uniform float uOpacity;
uniform float uIceSurface;
uniform float uWinterVegetation; // 0 [0, 1] Winter plant color
uniform vec4 uHeldLight; // World position.xyz and block-light level.w

// @header Свет
uniform float uEntityLight;  // 0 [0, 1] Свет из цвета объекта
uniform float uDaylight;     // 1 [0, 1] Дневной свет
uniform vec3 uTint;          // color 1 1 1 Оттенок материала

// @header Туман
uniform vec3 uFogColor;      // color 0.7 0.82 1 Цвет тумана
uniform float uFogStart;     // 60 [0, 400] Начало тумана
uniform float uFogEnd;       // 110 [0, 500] Конец тумана
uniform float uUnderwater;   // 0 [0, 1] Камера в воде

// Числа оригинала — в sRGB (он умножает цвета в этом пространстве), движок
// же считает в линейном: множители переводятся туда.
vec3 toLinear(vec3 c) {
    return mix(c / 12.92, pow((c + 0.055) / 1.055, vec3(2.4)), step(0.04045, c));
}
vec3 toSrgb(vec3 c) {
    return mix(c * 12.92, 1.055 * pow(max(c, vec3(0.0)), vec3(1.0 / 2.4)) - 0.055, step(0.0031308, c));
}

void main() {
    vec4 tex = texture(uAtlas, vUV);
    if (vBiomeMode == 1 || (vBiomeMode == 2 && tex.a < 0.75))
        tex.rgb = toLinear(toSrgb(tex.rgb) * vBiomeTint);
    if (vBiomeMode == 2) tex.a = 1.0; // alpha carries an overlay mask, not transparency
    bool ironBars = vLight.x >= 16.0;
    if (ironBars ? tex.a <= 0.1 : (tex.a < 0.5 && uOpacity >= 0.999)) discard;

    vec3 n = normalize(vNormal);
    float side;
    if (n.y > 0.5) side = 1.0;
    else if (n.y < -0.5) side = 0.5;
    else if (abs(n.z) > 0.5) side = 0.8;
    else side = 0.6;
    float ao = clamp(length(vNormal), 0.0, 1.0);
    if (uIceSurface > 0.5) { side = 1.0; ao = 1.0; if (tex.a < 0.01) discard; }

    // Уровни света: у участка — из вершины; у предмета, руки, стрелы — из
    // цвета объекта (уровни клетки, где он стоит: небо/15, блоки/15).
    vec2 level = vLight - vec2(ironBars ? 16.0 : 0.0, 0.0);
    vec3 tint = vTint;
    if (uEntityLight > 0.5) {
        level = toSrgb(vTint).xy * 15.0;
        tint = vec3(1.0);
    }
    // Ячейка карты: X — блоки, Y — небо; центры ячеек — (уровень + 0.5)/16.
    vec3 lm = textureLod(uLightCells, (vec2(level.y, level.x) + 0.5) / 16.0, 0.0).rgb;
    if (uHeldLight.w > level.y) {
        vec3 delta = vWorld - uHeldLight.xyz;
        float d2 = dot(delta, delta);
        if (d2 < 56.25) {
            float moving = uHeldLight.w * (1.0 - sqrt(d2) / 7.5);
            if (moving > level.y) {
                float low = floor(moving);
                float sky = (level.x + 0.5) / 16.0;
                vec3 a = textureLod(uLightCells, vec2((low + 0.5) / 16.0, sky), 0.0).rgb;
                vec3 b = textureLod(uLightCells, vec2((low + 1.5) / 16.0, sky), 0.0).rgb;
                lm = mix(a, b, fract(moving));
            }
        }
    }
    // Old worlds retain the original baked tiles. Seasonal desaturation
    // also applies to already climate-colored vegetation in the new world.
    float green = smoothstep(0.018, 0.16, tex.g - max(tex.r, tex.b));
    float gray = dot(tex.rgb, vec3(0.213, 0.715, 0.072));
    vec3 albedo = mix(tex.rgb, vec3(gray * 0.98, gray, gray * 1.02),
                      clamp(uWinterVegetation, 0.0, 1.0) * 0.23 * green);
    vec3 color = albedo * uTint * tint * lm * toLinear(vec3(side * ao));

    // Only the four eye texels in this 64x32 skin bypass entity light.
    // The normal depth test and world fog still apply; no light is emitted.
    ivec2 pixel = ivec2(floor(vec2(vUV.x, 1.0 - vUV.y) * vec2(64.0, 32.0)));
    if (pixel.y == 12 && (pixel.x == 9 || pixel.x == 10 || pixel.x == 13 || pixel.x == 14))
        color = tex.rgb;

    float dist = length(vWorld - uViewPos);
    float fogStart = mix(uFogStart, 0.0, uUnderwater);
    float fogEnd = mix(uFogEnd, 14.0, uUnderwater);
    vec3 fogColor = mix(uFogColor, vec3(0.05, 0.12, 0.35) * max(uDaylight, 0.15), uUnderwater);
    float fog = clamp((dist - fogStart) / max(fogEnd - fogStart, 0.001), 0.0, 1.0);
    color = mix(color, fogColor, fog);

    float alpha = uOpacity < 0.999 ? tex.a * uOpacity * vAlpha : 1.0;
    FragColor = vec4(color, alpha);
}
