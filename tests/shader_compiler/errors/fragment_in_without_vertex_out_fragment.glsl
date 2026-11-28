uniform mat4 view_projection;
uniform sampler2D tex;
uniform vec4 tint = vec4(1.0);

in vec2 uv;

in vec4 vertex_color;

out vec4 final_color;

void main() {
	final_color = texture(tex, uv) * vertex_color;
}
