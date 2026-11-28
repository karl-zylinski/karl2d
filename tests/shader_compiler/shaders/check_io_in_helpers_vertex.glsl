uniform mat4 view_projection;
uniform float zero;

in vec3 position;
in vec2 texcoord;
in vec4 color;

out vec2 uv;
out vec3 extra;
flat out int marker;

vec4 transformed_position() {
	return view_projection * vec4(position, 1.0);
}

void write_outputs(float scale) {
	uv = texcoord;
	extra = vec3(texcoord * scale, color.a);
	marker = gl_InstanceID == 0 ? 7 : 0;
}

void write_position() {
	gl_Position = transformed_position();
}

void main() {
	write_outputs(3.0);
	write_position();
	extra.z *= 0.5;
}
