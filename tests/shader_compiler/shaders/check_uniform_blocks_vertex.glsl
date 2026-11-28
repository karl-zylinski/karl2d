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

in vec3 position;
in vec2 texcoord;
in vec4 color;

out vec2 uv;
out float vertex_time;

void main() {
	uv = texcoord;
	vertex_time = time + extra.block_single;
	gl_Position = view_projection * vec4(position, 1.0);
}
