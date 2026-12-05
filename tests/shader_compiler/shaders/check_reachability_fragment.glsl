uniform float zero;

float shared_global = 1.0;

float leaf_discard(float x) {
	if (x > 1000.0) {
		discard;
	}

	return x;
}

float mid_discard(float x) {
	return leaf_discard(x) + 1.0;
}

float top_discard(float x) {
	return mid_discard(x) * 2.0;
}

float slope_leaf(float x) {
	return abs(dFdx(x)) + abs(dFdy(x));
}

float diamond_leaf(float x) {
	shared_global += 1.0;
	return x + shared_global;
}

float diamond_left(float x) {
	return diamond_leaf(x) * 2.0;
}

float diamond_right(float x) {
	return diamond_leaf(x) * 3.0;
}

float diamond_top(float x) {
	return diamond_left(x) + diamond_right(x);
}

float never_called_fragment(float x) {
	return slope_leaf(x) * top_discard(x);
}

in vec2 uv;
flat in float diamond_from_vertex;

out vec4 final_color;

bool near(float a, float b) {
	return abs(a - b) < 0.0001;
}

bool run_cell(int cell) {
	if (cell == 0) {
		return near(diamond_from_vertex, 18.0);
	}

	if (cell == 1) {
		return near(top_discard(1.0 + zero), 4.0);
	}

	if (cell == 2) {
		return near(diamond_top(1.0 + zero), 18.0) && near(shared_global, 3.0);
	}

	if (cell == 3) {
		return near(slope_leaf(uv.x * 256.0), 1.0);
	}

	return true;
}

void main() {
	int cell = int(uv.x * 4.0) + int(uv.y * 4.0) * 4;
	final_color = run_cell(cell) ? vec4(0.0, 1.0, 0.0, 1.0) : vec4(1.0, 0.0, 0.0, 1.0);
}
