#if (1 && defined(FOO)
#endif
uniform mat4 view_projection;

out vec4 final_color;

void main() {
	final_color = vec4(1.0);
}
