uniform mat4 view_projection;
in vec3 position;
in vec2 texcoord;
in vec4 color;
out vec2 uv;
float only_in_vertex(float x) { return x; }
void main() {
	uv = texcoord;
	gl_Position = view_projection * vec4(position, 1.0);
}
