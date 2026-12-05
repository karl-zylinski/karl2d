uniform float zero;

struct Inner {
	float values[3];
	vec3 v;
};

struct Outer {
	Inner inner[2];
	int n;
};

in vec2 uv;
in vec4 swizzled;

out vec4 final_color;

bool near(float a, float b) {
	return abs(a - b) < 0.0001;
}

void add_one(inout float x) {
	x += 1.0;
}

void set_two(out vec2 v) {
	v = vec2(2.0, 5.0);
}

void bump(inout Inner i) {
	i.values[1] += 10.0;
	i.v.yz *= 2.0;
}

bool run_cell(int cell) {
	int z = int(zero);

	if (cell == 0) {
		return near(swizzled.x, 1.0) && near(swizzled.y, 2.0) && near(swizzled.z, 3.0) && near(swizzled.w, 4.0);
	}

	if (cell == 1) {
		Outer o;
		o.n = 0;
		o.inner[1 + z].values[2 - z] = 5.0;
		o.inner[1].values[2] *= 2.0;
		o.inner[z].v = vec3(1.0);
		o.inner[z].v.zx = vec2(3.0, 9.0);
		o.n++;
		++o.n;
		return near(o.inner[1].values[2], 10.0) && near(o.inner[0].v.x, 9.0) && near(o.inner[0].v.z, 3.0) && o.n == 2;
	}

	if (cell == 2) {
		float arr[3] = float[](1.0, 2.0, 3.0);
		add_one(arr[1 + z]);
		vec4 v = vec4(0.0);
		add_one(v.y);
		set_two(v.wz);
		return near(arr[1], 3.0) && near(v.y, 1.0) && near(v.z, 5.0) && near(v.w, 2.0);
	}

	if (cell == 3) {
		Outer o;
		o.inner[1].values[1] = 1.0;
		o.inner[1].v = vec3(1.0, 2.0, 3.0);
		bump(o.inner[1 + z]);
		return near(o.inner[1].values[1], 11.0) && near(o.inner[1].v.y, 4.0) && near(o.inner[1].v.z, 6.0) && near(o.inner[1].v.x, 1.0);
	}

	if (cell == 4) {
		mat3 m = mat3(1.0);
		m[1 + z][2] = 7.0;
		m[2] += vec3(1.0);
		m[z].y = 4.0;
		return near(m[1][2], 7.0) && near(m[2][2], 2.0) && near(m[0][1], 4.0);
	}

	if (cell == 5) {
		int i = 3;
		int a = i++;
		int b = ++i;
		int c = i--;
		int d = --i;
		return a == 3 && b == 5 && c == 5 && d == 3 && i == 3;
	}

	if (cell == 6) {
		vec3 v = vec3(1.0, 2.0, 3.0);
		v.xy = v.yx;
		v.z = v.x = 7.0;
		return near(v.x, 7.0) && near(v.y, 1.0) && near(v.z, 7.0);
	}

	return true;
}

void main() {
	int cell = int(uv.x * 4.0) + int(uv.y * 4.0) * 4;
	final_color = run_cell(cell) ? vec4(0.0, 1.0, 0.0, 1.0) : vec4(1.0, 0.0, 0.0, 1.0);
}
