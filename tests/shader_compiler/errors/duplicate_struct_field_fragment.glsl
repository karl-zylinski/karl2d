uniform mat4 view_projection;
uniform sampler2D tex;
uniform vec4 tint = vec4(1.0);

struct Light {
	vec3 color;
	float radius;
	vec3 color;
};

in vec2 uv;

out vec4 final_color;

void main() {
	final_color = texture(tex, uv) * tint;
}
