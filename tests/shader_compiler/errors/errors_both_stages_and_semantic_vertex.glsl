uniform mat4 view_projection;
in vec3 position;
in vec2 texcoord;
in vec4 color;
out vec2 uv;
void main() {
	int x = 1.5;
	uv = texcoord;
	gl_Position = view_projection * vec4(position, 1.0);
}
