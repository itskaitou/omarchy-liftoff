#version 440
// What Hyprland does with the colors of a blur, over one made here. Of the source, only this: see build.sh.
layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;
layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    float radius;
    vec2 size;
    float pad;
    float passes;
    float vibrancy;
    float darkness;
    float brightness;
    float noise;
};
layout(binding = 1) uniform sampler2D source;

// Two quarter circles that meet at x = a.
float knee(float x, float a) {
    return x <= a ? a - sqrt(max(0.0, a * a - x * x)) : a + sqrt(max(0.0, (1.0 - a) * (1.0 - a) - (x - 1.0) * (x - 1.0)));
}
// More saturation, for what has some and is not dark. Hue and lightness stay.
vec3 vivid(vec3 c) {
    float low = min(c.r, min(c.g, c.b)), high = max(c.r, max(c.g, c.b)), light = (low + high) * 0.5;
    float room = 2.0 * min(light, 1.0 - light);
    if (high - low < 0.0005 || room < 0.0005) return c;
    float s = (high - low) / room, bright = knee(sqrt(dot(c * c, vec3(0.299, 0.587, 0.114))), 0.8 * (1.0 - darkness));
    float u = 1.0 - s * cos(0.93), v = 1.0 - bright * sin(0.93), mid = 0.11 * (1.0 - darkness);
    float more = clamp(s + smoothstep(mid - 0.33, mid + 0.33, 1.0 - u * u - v * v) * vibrancy / passes, 0.0, 1.0);
    return light + (c - light) * more / s;
}
void main() {
    vec2 at = qt_TexCoord0 * size;
    vec3 c = texture(source, (at + pad) / (size + 2.0 * pad)).rgb;
    if (vibrancy > 0.0) for (int i = 0; i < int(min(passes, 8.0) + 0.5); i++) c = vivid(c);
    c += (fract(sin(dot(floor(at * 2.0), vec2(12.9898, 78.233))) * 43758.5453) - 0.5) * noise;
    vec2 q = abs(at - size * 0.5) - size * 0.5 + radius;
    float d = length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - radius;
    float inside = radius > 0.0 ? clamp(0.5 - d / max(fwidth(d), 0.0001), 0.0, 1.0) : 1.0;
    fragColor = vec4(clamp(c, 0.0, 1.0) * min(brightness, 1.0), 1.0) * inside * qt_Opacity;
}
