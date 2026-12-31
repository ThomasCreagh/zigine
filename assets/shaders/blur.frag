#version 330 core

in vec2 uv;

out vec3 blurred;

uniform sampler2D image;
uniform bool horizontal;

void main()
{
    vec2 texel = 1.0 / textureSize(image, 0); // size of one pixel in uv
    vec2 dir = horizontal ? vec2(texel.x, 0.0) : vec2(0.0, texel.y);

    // https://learnopengl.com/Advanced-Lighting/Bloom
    float weights[5] = float[](0.227027, 0.1945946, 0.1216216, 0.054054, 0.016216);
    vec3 sum = texture(image, uv).rgb * weights[0]; // centre pixel
    for (int i = 1; i < 5; i++) {
        sum += texture(image, uv + dir * i).rgb * weights[i];
        sum += texture(image, uv - dir * i).rgb * weights[i];
    }
    blurred = sum;
}
