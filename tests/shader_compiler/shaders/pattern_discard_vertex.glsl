uniform mat4 view_projection;

void discard_outside_circle(ivec2 p, int radius) {
	ivec2 d = p - ivec2(128);

	if (d.x * d.x + d.y * d.y > radius * radius) {
		discard;
	}
}

bool in_hole(ivec2 p) {
	ivec2 tile = p / 16;
	return (tile.x + tile.y) % 2 == 0;
}

in vec3 position;
in vec2 texcoord;
in vec4 color;

out vec2 uv;

void main() {
	uv = texcoord;
	gl_Position = view_projection * vec4(position, 1.0);
}
