uniform mat4 view_projection;
uniform float zero;

const float PIXEL = 1.0 / 256.0;

bool near(float a, float b) {
	return abs(a - b) < 0.00001;
}

float pixel_width(float v) {
	return fwidth(v);
}

vec2 abs_dx_dy(float v) {
	return vec2(abs(dFdx(v)), abs(dFdy(v)));
}

in vec3 position;
in vec2 texcoord;
in vec4 color;

out vec2 uv;
out vec3 ramp;

void main() {
	uv = texcoord;
	ramp = vec3(texcoord.x * 3.0 + texcoord.y, texcoord.y * 256.0, 1.0 - texcoord.x);
	gl_Position = view_projection * vec4(position, 1.0);
}
