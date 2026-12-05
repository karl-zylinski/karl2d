uniform vec2 u;
in vec2 uv;
out vec4 final_color;
void set(out float x) { x = 1.0; }
void main() {
	set(u.x);
	final_color = vec4(uv, u.y, 1.0);
}
