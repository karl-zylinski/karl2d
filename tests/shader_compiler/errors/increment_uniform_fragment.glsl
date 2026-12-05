uniform float u;
in vec2 uv;
out vec4 final_color;
void main() {
	u++;
	final_color = vec4(uv, u, 1.0);
}
