uniform mat4 view_projection;
uniform sampler2D tex;
uniform vec4 tint = vec4(1.0);

in vec3 position;
in vec2 texcoord;
in int vertex_index;

out vec2 uv;

void main() {
	uv = texcoord + float(vertex_index);
	gl_Position = view_projection * vec4(position, 1.0);
}
