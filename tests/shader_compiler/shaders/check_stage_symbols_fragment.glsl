uniform float zero;
uniform float fragment_only_value;

struct Pair {
	vec2 a;
	int b;
	float c;
};

vec3 stage_value = vec3(1.0, 2.0, 3.0);
float counter = 0.5;

float combine(Pair p, float extra) {
	return p.a.x + p.a.y + float(p.b) + p.c + extra;
}

int overload(int x) {
	return x * 3;
}

in vec2 uv;
flat in float from_vertex;

out vec4 final_color;

bool near(float a, float b) {
	return abs(a - b) < 0.0001;
}

bool run_cell(int cell) {
	int z = int(zero);
	stage_value += zero;
	counter += zero;

	if (cell == 0) {
		return near(from_vertex, 1113.0);
	}

	if (cell == 1) {
		Pair p = Pair(vec2(1.0, 2.0 + zero), 3 + z, 4.0);
		return near(combine(p, 5.0), 15.0);
	}

	if (cell == 2) {
		return near(stage_value.z, 3.0) && near(counter, 0.5);
	}

	if (cell == 3) {
		return overload(2 + z) == 6;
	}

	if (cell == 4) {
		float total = 0.0;

		for (int i = z; i < 3; i++) {
			float stage_value = float(i);
			total += stage_value;
		}

		for (int i = z; i < 2; i++) {
			vec2 stage_value = vec2(float(i), 10.0);
			total += stage_value.y;
		}

		return near(total, 23.0) && near(stage_value.x, 1.0);
	}

	if (cell == 5) {
		float counter = 7.0 + zero;
		{
			int counter = 2 + z;
			counter += 1;

			if (counter != 3) {
				return false;
			}
		}
		return near(counter, 7.0);
	}

	if (cell == 6) {
		return near(fragment_only_value, 0.0);
	}

	return true;
}

void main() {
	int cell = int(uv.x * 4.0) + int(uv.y * 4.0) * 4;
	final_color = run_cell(cell) ? vec4(0.0, 1.0, 0.0, 1.0) : vec4(1.0, 0.0, 0.0, 1.0);
}
