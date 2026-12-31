#version 330 core

in vec2 uv;

out vec3 finalColour;

uniform sampler2D colour;
uniform sampler2D bloom;
uniform float bloomStrength;
uniform bool bloomEnabled;

void main()
{
    vec3 bloomPx = texture(bloom, uv).rgb;
    vec3 colourPx = texture(colour, uv).rgb;
    vec3 colourBloom = bloomEnabled ? colourPx + (bloomPx * bloomStrength): colourPx;
    vec3 toneMap = colourBloom / (1.0 + colourBloom);
    vec3 gamma = pow(toneMap, vec3(1.0 / 2.2));
    finalColour = gamma;
}
