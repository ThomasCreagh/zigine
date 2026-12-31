#version 330 core

// gPosition.w = 0 means there dont render it
// gPosition.w = 1 means there is some xyz here to render
layout(location = 0) out vec4 gPosition;
layout(location = 1) out vec4 gNormal;
layout(location = 2) out vec4 gAlbedo;

in vec2 uv;
in vec3 worldPosition;
in vec3 worldNormal;
in vec4 lightSpacePosition;

uniform vec3 diffuseColour;
uniform sampler2D diffuseTexture;
uniform bool hasDiffuseTexture;
uniform bool hasDebugTint;
uniform vec3 debugTint;
uniform int lightSlot, materialKind;

void main()
{
    gPosition = vec4(worldPosition, 1.0);
    vec3 normal = normalize(worldNormal);
    if (!gl_FrontFacing) normal = -normal;
    gNormal = vec4(normal, float(lightSlot));
    gAlbedo = vec4(diffuseColour, 0.0);
    gAlbedo.a = float(materialKind) / 255.0;
    if (hasDiffuseTexture) {
        gAlbedo.rgb *= texture(diffuseTexture, uv).rgb;
    }
    if (hasDebugTint) {
        gAlbedo.rgb = mix(gAlbedo.rgb, debugTint, 0.6);
    }
}
