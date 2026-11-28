uniform mat4 view_projection;

layout(std140, binding = 2) uniform Params {
	float strength;
};

out vec4 final_color;

void main() {
	final_color = vec4(strength);
}
