uniform mat4 view_projection;
uniform sampler2D tex;
uniform vec4 tint = vec4(1.0);

in vec3 position;
in vec2 texcoord;
in vec4 color;

out vec2 uv;
out mat2 rotation;

void main() {
	uv = texcoord;
	rotation = mat2(1.0);
	gl_Position = view_projection * vec4(position, 1.0);
}
