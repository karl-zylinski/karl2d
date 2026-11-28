uniform mat4 view_projection;
uniform sampler2D tex;
uniform vec4 tint = vec4(1.0);

in vec3 position;
in vec2 texcoord;
in vec4 color;

out vec2 uv;

vec2 flip(vec2 p) {
	return vec2(p.x, 1.0 - p.y);
}

void main() {
	uv = texcoord;
	gl_Position = view_projection * vec4(position, 1.0);
}
