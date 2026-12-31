#version 330 core

in vec2 uv;

out vec3 bright;

uniform sampler2D colour;
uniform float threshold;

void main()
{
    vec3 colourPx = texture(colour, uv).rgb;
    float maxValue = max(colourPx.r, max(colourPx.g, colourPx.b));
    if (maxValue > threshold) {
        bright = colourPx;
    } else {
        bright = vec3(0.0);
    }
}
