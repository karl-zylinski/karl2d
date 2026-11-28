uniform mat4 view_projection;

float first() {
	struct Local {
		float value;
	};

	Local l = Local(1.0);
	return l.value;
}

float second() {
	Local l = Local(2.0);
	return l.value;
}

in vec3 position;
in vec2 texcoord;
in vec4 color;

void main() {
	gl_Position = view_projection * vec4(position, 1.0);
}
