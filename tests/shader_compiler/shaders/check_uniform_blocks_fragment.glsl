uniform mat4 view_projection;

layout(std140) uniform Frame {
	float time;
	vec2 resolution;
};

uniform Extra {
	vec3 block_zero;
	float block_weights[2], block_single;
	mat2 block_matrix;
} extra;

float scaled_time(float scale) {
	return time * scale;
}

in vec2 uv;
in float vertex_time;

out vec4 final_color;

void main() {
	bool ok = time == 1.25 && resolution == vec2(256.0) && scaled_time(2.0) == 2.5 && vertex_time == 1.25;
	ok = ok && extra.block_zero == vec3(0.0) && extra.block_weights[1] == 0.0 && extra.block_single == 0.0;
	ok = ok && extra.block_matrix[1] == vec2(0.0);
	final_color = ok ? vec4(0.0, 1.0, 0.0, 1.0) : vec4(1.0, 0.0, 0.0, 1.0);
}
