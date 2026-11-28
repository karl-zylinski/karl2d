#if (1 && defined(FOO)
#endif
uniform mat4 view_projection;

in vec3 position;
in vec2 texcoord;
in vec4 color;

void main() {
	gl_Position = view_projection * vec4(position, 1.0);
}
