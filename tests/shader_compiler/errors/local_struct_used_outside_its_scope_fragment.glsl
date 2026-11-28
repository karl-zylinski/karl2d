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

out vec4 final_color;

void main() {
	final_color = vec4(first() + second());
}
