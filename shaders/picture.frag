#version 440
// A window's picture with round corners. Of the source, only this: qsb makes picture.frag.qsb of it, see build.sh.
layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;
layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    float radius;
    vec2 size;
};
layout(binding = 1) uniform sampler2D source;
void main() {
    vec2 q = abs((qt_TexCoord0 - 0.5) * size) - size * 0.5 + radius;
    float d = length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - radius;
    float edge = max(fwidth(d), 0.0001);
    float inside = radius > 0.0 ? clamp(0.5 - d / edge, 0.0, 1.0) : 1.0;
    // A little to the sharper side of what the size asks for, or small text goes pale.
    fragColor = texture(source, qt_TexCoord0, -0.6) * inside * qt_Opacity;
}
