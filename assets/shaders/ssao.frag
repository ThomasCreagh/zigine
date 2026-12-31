#version 330 core

// placeholder: 1.0 = open, 0.0 = fully occluded

in vec2 uv;

out float occlusion;

uniform sampler2D gPosition;
uniform sampler2D gNormal;
uniform sampler2D noise;
uniform vec3 samples[32];
uniform mat4 view;
uniform mat4 projection;
uniform vec2 noiseScale;
uniform float radius;
uniform float bias;

void main()
{
    vec4 position = texture(gPosition, uv);
    if (position.w == 0.0) {
        occlusion = 1.0;
        return;
    }
    vec3 normal = normalize(texture(gNormal, uv).xyz);
    vec3 r = texture(noise, uv * noiseScale).xyz;
    vec3 tangent = normalize(r - normal * dot(r, normal));
    vec3 bitangent = cross(normal, tangent);
    mat3 TBN = mat3(tangent, bitangent, normal);

    float pixelDepth = (view * vec4(position.xyz, 1.0)).z;

    float blocked = 0.0;
    for (int i = 0; i < 32; i++) {
        vec3 samplePos = position.xyz + TBN * samples[i] * radius;

        vec4 clip = projection * view * vec4(samplePos, 1.0);
        vec2 sampleUv = clip.xy / clip.w * 0.5 + 0.5; // NDC range(-1..1) -> uv range(0..1)

        float sampleDepth = (view * vec4(samplePos, 1.0)).z;
        float sceneDepth = (view * vec4(texture(gPosition, sampleUv).xyz, 1.0)).z;

        if (sceneDepth >= sampleDepth + bias) {
            float range = smoothstep(0.0, 1.0, radius / abs(pixelDepth - sceneDepth));
            blocked += range;
        }

    }
    occlusion = 1.0 - (blocked / 32.0);
}
