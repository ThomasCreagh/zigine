#version 330 core

// bottom left corner of the screen is the right angle
// top right of the screen touches the hypotenuse
// this is used to call frag shaders on every pixel

out vec2 uv;

void main() {
    // vertex 0, 1, 2 → (0,0), (2,0), (0,2)
    vec2 corner = vec2((gl_VertexID << 1) & 2, gl_VertexID & 2);

    uv = corner;
    gl_Position = vec4(corner * 2.0 - 1.0, 0.0, 1.0);
}
