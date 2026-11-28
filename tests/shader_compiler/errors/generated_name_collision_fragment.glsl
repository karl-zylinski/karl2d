uniform mat4 view_projection;
uniform float zero;

float Karl2D_Constants = 1.0;

out vec4 final_color;

void main() {
	bool ok = Karl2D_Constants + zero == 1.0;
	final_color = ok ? vec4(0.0, 1.0, 0.0, 1.0) : vec4(1.0, 0.0, 0.0, 1.0);
}
