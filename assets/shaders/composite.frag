#version 330 core

in vec2 uv;

out vec3 finalColour;

uniform sampler2D gPosition, gNormal, gAlbedo, shadowMap, ssao;
uniform vec3 background;
uniform mat4 lightVP;
uniform int debugView;
uniform bool ssaoEnabled;

uniform vec3 lightPositions[32];
uniform vec3 lightIntensities[32];
uniform int shadowSlot;

float calculateShadow(vec4 lightSpace, float cosine) {
    if (lightSpace.w <= 0.0) {
        return 1.0;
    }
    vec3 ndc = lightSpace.xyz / lightSpace.w;
    if (abs(ndc.x) > 1.0 || abs(ndc.y) > 1.0 || ndc.z < -1.0) {
        return 1.0;
    }
    vec3 shadowCoords = ndc * 0.5 + 0.5;
    vec2 shadowUV = shadowCoords.xy;
    float depth = shadowCoords.z;
    if (depth > 1.0) {
        return 1.0;
    }
    float existingDepth = texture(shadowMap, shadowUV).r;
    float bias = clamp(0.002 * tan(acos(cosine)), 0.0005, 0.01);
    if (depth >= existingDepth + bias) {
        return 0.2;
    }
    return 1.0;
}

void main()
{
    vec4 position = texture(gPosition, uv);
    vec4 normal = texture(gNormal, uv);
    vec4 albedo = texture(gAlbedo, uv);

    int kind = int(albedo.a * 255.0 + 0.5);

    if (position.w == 0) {
        finalColour = background;
        return;
    }

    int slot = int(normal.w + 0.5);
    vec3 lightPos = lightPositions[slot];
    vec3 intensity = lightIntensities[slot];

    if (debugView == 1) {
        finalColour = fract(position.xyz / 100.0);
        return;
    } else if (debugView == 2) {
        finalColour = normal.xyz;
        return;
    } else if (debugView == 3) {
        finalColour = albedo.rgb;
        return;
    } else if (debugView == 0) {
        if (kind == 1) {
            finalColour = albedo.rgb * 4.0;
            return;
        }
        vec3 toLight = lightPos - position.xyz;
        float r = length(toLight);
        vec3 L = normalize(toLight);
        float cosine = max(dot(normal.xyz, L), 0.0);
        vec4 lightSpacePosition = lightVP * vec4(position.xyz + normal.xyz * 3.0, 1.0);
        bool receivesShadow = slot == shadowSlot && normal.y > 0.3;
        float shadow = receivesShadow ? calculateShadow(lightSpacePosition, cosine) : 1.0;
        float ao = ssaoEnabled ? texture(ssao, uv).r : 1.0;
        vec3 ambient = 0.08 * albedo.rgb * ao;
        vec3 litColour = ambient + shadow * albedo.rgb * intensity * cosine / (r * r);
        finalColour = litColour; //HDR
    }
}
