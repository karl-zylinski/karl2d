uniform mat4 view_projection;
uniform sampler2D tex;
uniform vec4 tint = vec4(1.0);

in vec2 uv;

out vec4 final_color;

void main() {
	mat2x3 m = mat2x3(1.0);
	final_color = vec4(m * uv, 1.0);
}
