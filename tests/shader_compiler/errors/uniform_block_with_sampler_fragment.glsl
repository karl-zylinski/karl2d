uniform mat4 view_projection;

uniform Params {
	float strength;
	sampler2D tex;
};

out vec4 final_color;

void main() {
	final_color = vec4(strength);
}
