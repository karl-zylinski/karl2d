struct S { float a; };
const S s = S(1.0);
in vec2 uv;
out vec4 final_color;
void main() {
	s.a = 2.0;
	final_color = vec4(uv, s.a, 1.0);
}
