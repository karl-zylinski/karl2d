uniform mat4 view_projection;
uniform float shared_u;
in vec3 position;
in vec2 texcoord;
in vec4 color;
out vec2 uv;
void main() {
	uv = texcoord * shared_u;
	gl_Position = view_projection * vec4(position, 1.0);
}
