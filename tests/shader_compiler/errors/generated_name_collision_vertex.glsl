uniform mat4 view_projection;
uniform float zero;

float Karl2D_Constants = 1.0;

in vec3 position;
in vec2 texcoord;
in vec4 color;

void main() {
	gl_Position = view_projection * vec4(position, Karl2D_Constants);
}
