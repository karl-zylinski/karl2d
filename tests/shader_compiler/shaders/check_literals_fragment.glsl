uniform mat4 view_projection;
uniform float zero;

bool near(float a, float b) {
	return abs(a - b) < 0.00001;
}

in vec2 uv;

out vec4 final_color;

bool run_cell(int cell) {
	int iz = int(zero);
	uint uz = uint(zero);

	if (cell == 0) {
		return near(1. + zero, 1.0) && near(.5 + zero, 0.5) && near(1e3 + zero, 1000.0) && near(1.5E-2 + zero, 0.015) && near(1e+2 + zero, 100.0) && near(2.0f + zero, 2.0) && near(2.5F + zero, 2.5);
	}

	if (cell == 1) {
		return 0xFF + iz == 255 && 0xff + iz == 255 && 0x0 + iz == 0 && 0xFFFFFFFF + iz == -1 && 0x80000000u + uz == 2147483648u && 10u + uz == 10U;
	}

	if (cell == 2) {
		return 010 + iz == 8 && 0777 + iz == 511 && iz == 00 && 017u + uz == 15u;
	}

	if (cell == 3) {
		float big = 3.4028235e38 + zero;
		return big > 3.4028e38 && big - 3.4028e38 < 1e34 && near((1e-30 + zero) * 1e30, 1.0) && near((0.000001 + zero) * 1000000.0, 1.0);
	}

	if (cell == 4) {
		return 2147483647 + iz == 0x7FFFFFFF && 4294967295u + uz == 0xFFFFFFFFu && -2147483647 - 1 + iz == int(0x80000000u + uz);
	}

	if (cell == 5) {
		return near(1.0e0 + zero, 1.0) && near(5E1 + zero, 50.0) && near(0.0e0 + zero, 0.0) && near(123.456e-1 + zero, 12.3456);
	}

	if (cell == 6) {
		float a = -1.0 + zero;
		float b = 2.0 - -a;
		float c = - -(2.0 + zero);
		int d = -(-(3 + iz));
		return near(a, -1.0) && near(b, 1.0) && near(c, 2.0) && d == 3 && near(-a, 1.0) && -(-a) == a;
	}

	if (cell == 7) {
		float tiny = 1e-7 + zero;
		float huge = 1e20 + zero;
		return tiny > 0.0 && tiny < 0.000001 && huge > 1e19 && near(huge / 1e20, 1.0);
	}

	return true;
}

void main() {
	int cell = int(uv.x * 4.0) + int(uv.y * 4.0) * 4;
	final_color = run_cell(cell) ? vec4(0.0, 1.0, 0.0, 1.0) : vec4(1.0, 0.0, 0.0, 1.0);
}
