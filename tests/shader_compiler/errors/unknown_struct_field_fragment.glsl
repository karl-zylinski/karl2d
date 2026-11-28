uniform mat4 view_projection;
uniform sampler2D tex;
uniform vec4 tint = vec4(1.0);

struct Light {
	vec3 color;
	float radius;
};

in vec2 uv;

out vec4 final_color;

void main() {
	Light l = Light(vec3(1.0), 2.0);
	final_color = vec4(l.colour, 1.0);
}
