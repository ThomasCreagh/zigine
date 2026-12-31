#version 330 core

in vec2 uv;

out vec3 finalColour;

uniform sampler2D colour;
uniform sampler2D bloom;
uniform float bloomStrength;

void main()
{
    vec3 bloomPx = texture(bloom, uv).rgb;
    vec3 colourPx = texture(colour, uv).rgb + (bloomPx * bloomStrength);
    vec3 toneMap = colourPx / (1.0 + colourPx);
    vec3 gamma = pow(toneMap, vec3(1.0 / 2.2));
    finalColour = gamma;
}
