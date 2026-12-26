#version 330 core

// Input, in stb_easy_font pixels, y downwards
layout(location = 0) in vec2 vertexPosition;

uniform vec2 screenSize;
uniform vec2 offset;
uniform float scale;

void main() {
    vec2 pixel = offset + vertexPosition * scale;

    // pixels to NDC, flipping y so the top of the screen is +1
    vec2 ndc = vec2(
        pixel.x / screenSize.x * 2.0 - 1.0,
        1.0 - pixel.y / screenSize.y * 2.0
    );

    gl_Position = vec4(ndc, 0.0, 1.0);
}
