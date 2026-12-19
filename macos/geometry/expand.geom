#version 450
layout(points) in;
layout(triangle_strip, max_vertices = 8) out;
void main() {
    vec4 center = gl_in[0].gl_Position;
    if (center.z > 0.5) return;
    for (int strip = 0; strip < 2; ++strip) {
        for (int i = 0; i < 4; ++i) {
            vec2 offset = vec2(float(i / 2), float(i % 2)) * 0.25;
            gl_Position = center + vec4(offset + vec2(strip * 0.375, 0), 0, 0);
            EmitVertex();
        }
        EndPrimitive();
    }
}
