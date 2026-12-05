uniform vec2 shared_u;
in vec2 uv;
out vec4 final_color;
void main() {
	final_color = vec4(uv * shared_u, 0.0, 1.0);
}
