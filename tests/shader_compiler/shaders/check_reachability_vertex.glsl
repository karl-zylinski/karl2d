uniform mat4 view_projection;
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

float dead_root(float x) {
	return slope_leaf(x) + top_discard(x);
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

in vec3 position;
in vec2 texcoord;
in vec4 color;

out vec2 uv;
flat out float diamond_from_vertex;

void main() {
	uv = texcoord;
	diamond_from_vertex = diamond_top(1.0 + zero);
	gl_Position = view_projection * vec4(position, 1.0);
}
