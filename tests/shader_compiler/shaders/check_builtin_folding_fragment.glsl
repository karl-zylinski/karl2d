uniform float zero;

const int folded_size = max(2, 3) + min(4, 1) + abs(-2) + clamp(9, 0, 1);
const float folded_f = abs(-2.5) + sign(-3.0) + min(1.0, 2.0) + max(1.0, 2.0) + clamp(5.0, 0.0, 1.0);
const vec2 folded_v = abs(vec2(-1.0, 2.0)) + min(vec2(5.0), vec2(1.0, 7.0));
const ivec3 folded_iv = clamp(ivec3(-5, 3, 9), ivec3(0), ivec3(4)) + abs(ivec3(-1, -2, 3)) + sign(ivec3(-7, 0, 7));

in vec2 uv;

out vec4 final_color;

bool near(float a, float b) {
	return abs(a - b) < 0.0001;
}

bool run_cell(int cell) {
	float zf = zero;
	int z = int(zero);

	if (cell == 0) {
		float arr[folded_size];
		return arr.length() == 7 && folded_size == max(2 + z, 3) + min(4 + z, 1) + abs(-2 + z) + clamp(9 + z, 0, 1);
	}

	if (cell == 1) {
		return near(folded_f, abs(-2.5 + zf) + sign(-3.0 + zf) + min(1.0 + zf, 2.0) + max(1.0 + zf, 2.0) + clamp(5.0 + zf, 0.0, 1.0)) && near(folded_f, 5.5);
	}

	if (cell == 2) {
		return near(folded_v.x, 2.0) && near(folded_v.y, 7.0);
	}

	if (cell == 3) {
		return folded_iv == ivec3(0, 5, 8) && folded_iv == clamp(ivec3(-5 + z, 3, 9), ivec3(0), ivec3(4)) + abs(ivec3(-1, -2 + z, 3)) + sign(ivec3(-7, z, 7));
	}

	if (cell == 4) {
		return near(sign(0.0), sign(zf)) && near(sign(-0.0), 0.0) && sign(0) == 0 && abs(0) == 0;
	}

	if (cell == 5) {
		return min(-3, 2) == -3 && max(-3, -2) == -2 && near(min(-0.5, -0.25), -0.5) && min(uint(3), uint(2)) == 2u && max(5u, 6u) == 6u && clamp(10u, 1u, 4u) == 4u;
	}

	if (cell == 6) {
		return near(clamp(-1.0, 0.0, 1.0), clamp(-1.0 + zf, 0.0, 1.0)) && near(abs(-0.0), 0.0) && abs(-7 + z) == abs(-7);
	}

	if (cell == 7) {
		return (min(3, 2) == 2) && (max(3, 2) == 3) && true;
	}

	return true;
}

void main() {
	int cell = int(uv.x * 4.0) + int(uv.y * 4.0) * 4;
	final_color = run_cell(cell) ? vec4(0.0, 1.0, 0.0, 1.0) : vec4(1.0, 0.0, 0.0, 1.0);
}
