uniform mat4 view_projection;

in vec3 position;
in vec2 texcoord;
in vec4 color;

out vec2 frag_texcoord;
out vec4 frag_color;

void main() {
	frag_texcoord = texcoord;
	frag_color = color;
	gl_Position = view_projection * vec4(position, 1.0);
}
