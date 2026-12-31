#version 330 core

// placeholder: box blur over the 4x4 noise tile

in vec2 uv;

out float blurred;

uniform sampler2D image;

void main()
{
    vec2 texel = 1.0 / textureSize(image, 0);
    float sum = 0.0;
    for (int x = -2; x < 2; x++) {
        for (int y = -2; y < 2; y++) {
            sum += texture(image, uv + vec2(x, y) * texel).r;
        }
    }
    blurred = sum / 16.0;
}
