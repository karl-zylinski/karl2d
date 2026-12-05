uniform mat4 view_projection;
uniform float zero;

in vec2 uv;
in vec3 extra;
flat in int marker;

out vec4 final_color;

bool near(float a, float b) {
	return abs(a - b) < 0.001;
}

float read_input_x() {
	return extra.x;
}

float frag_x() {
	return gl_FragCoord.x;
}

float frag_y() {
	return gl_FragCoord.y;
}

void write_color(bool ok) {
	final_color = ok ? vec4(0.0, 1.0, 0.0, 1.0) : vec4(1.0, 0.0, 0.0, 1.0);
}

void force_red_if(bool bad) {
	if (bad) {
		final_color.r = 1.0;
		final_color.g = 0.0;
	}
}

void main() {
	int cell = int(uv.x * 2.0) + int(uv.y * 2.0) * 2;
	bool ok = true;

	if (cell == 0) {
		ok = near(read_input_x(), uv.x * 3.0) && near(extra.y, uv.y * 3.0);
	} else if (cell == 1) {
		ok = near(extra.z, 0.5) && marker == 7;
	} else if (cell == 2) {
		ok = abs(frag_x() - uv.x * 256.0) < 0.01 && abs(frag_y() - uv.y * 256.0) < 0.01;
	} else {
		final_color = vec4(0.0, 1.0, 0.0, 1.0);
		force_red_if(uv.x > zero);
		ok = near(final_color.r, 1.0) && near(final_color.g, 0.0) && near(final_color.a, 1.0);
	}

	write_color(ok);
	force_red_if(final_color.g < 0.5 + zero);
}
