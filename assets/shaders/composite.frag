#version 330 core

in vec2 uv;

out vec3 finalColour;

uniform sampler2D gPosition, gNormal, gAlbedo, shadowMap;
uniform vec3 lightPosition, lightIntensity, background;
uniform mat4 lightVP;
uniform int debugView;

float calculateShadow(vec4 lightSpace) {
    if (lightSpace.w <= 0.0) {
        return 1.0;
    }
    vec3 ndc = lightSpace.xyz / lightSpace.w;
    vec3 shadowCoords = ndc * 0.5 + 0.5;
    vec2 shadowUV = shadowCoords.xy;
    float depth = shadowCoords.z;
    if (depth > 1.0) {
        return 1.0;
    }
    float existingDepth = texture(shadowMap, shadowUV).r;
    if (depth >= existingDepth + 1e-3) {
        return 0.2;
    }
    return 1.0;
}

void main()
{
    vec4 position = texture(gPosition, uv);
    vec4 normal = texture(gNormal, uv);
    vec4 albedo = texture(gAlbedo, uv);

    if (position.w == 0) {
        finalColour = background;
        return;
    }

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
        vec3 toLight = lightPosition - position.xyz;
        float r = length(toLight);
        vec3 L = normalize(toLight);
        float cosine = max(dot(normal.xyz, L), 0.0);
        vec4 lightSpacePosition = lightVP * vec4(position.xyz, 1.0);
        float shadow = calculateShadow(lightSpacePosition);
        vec3 litColour = shadow * albedo.rgb * lightIntensity * cosine / (r * r);
        vec3 toneMap = litColour / (1.0 + litColour);
        vec3 gamma = pow(toneMap, vec3(1.0 / 2.2));
        finalColour = gamma;
    }
}
