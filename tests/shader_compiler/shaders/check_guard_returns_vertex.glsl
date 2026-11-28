uniform mat4 view_projection;
uniform float fzero;

float two_guards(float x) {
	if (x < 1.0) {
		return 10.0;
	}

	float y = x * 2.0;

	if (y > 7.0) {
		if (y > 20.0) {
			return 30.0;
		}

		return 20.0;
	}

	y += 1.0;
	return y;
}

int guard_in_loop(int limit) {
	int sum = 0;

	for (int i = 0; i < 8; i++) {
		if (i == limit) {
			return sum;
		}

		sum += i;
	}

	if (sum > 100) {
		return -1;
	}

	return sum + 1000;
}

int guard_in_switch(int which, int v) {
	switch (which) {
	case 0:
		if (v > 5) {
			return 1;
		}

		v += 10;

	case 1:
		v += 100;
		break;

	default:
		return 3;
	}

	if (v > 105) {
		return v;
	}

	return 2;
}

void guard_out(float x, out float result) {
	result = 1.0;

	if (x > 2.0) {
		result = 5.0;
		return;
	}

	result += x;
}

in vec3 position;
in vec2 texcoord;
in vec4 color;

void main() {
	gl_Position = view_projection * vec4(position, 1.0);
}
