uniform mat4 view_projection;

uniform Params {
	float strength;
	sampler2D tex;
};

in vec3 position;
in vec2 texcoord;
in vec4 color;

void main() {
	gl_Position = view_projection * vec4(position, 1.0);
}
