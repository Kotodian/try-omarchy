#version 450
layout(triangles) in;
layout(triangle_strip, max_vertices = 4) out;
void main() {
    if (gl_PrimitiveIDIn == 1) return;
    for (int i = 0; i < 3; ++i) {
        gl_Position = gl_in[i].gl_Position;
        EmitVertex();
    }
    gl_Position = gl_in[1].gl_Position + gl_in[2].gl_Position - gl_in[0].gl_Position;
    EmitVertex();
}
