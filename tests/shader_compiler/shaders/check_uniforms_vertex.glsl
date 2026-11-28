uniform mat4 view_projection;

struct Material {
	vec4 tint;
	float roughness;
	vec3 normal;
	int id;
	float values[2];
};

const vec3 base_color = vec3(0.25, 0.5, 0.75);

uniform float time;
uniform vec2 resolution;
uniform float u_float = 1.5;
uniform int u_int = -3;
uniform uint u_uint = 7u;
uniform bool u_bool = true;
uniform vec2 u_vec2 = vec2(1.0, 2.0);
uniform vec3 u_vec3 = vec3(3.0);
uniform float u_after_vec3 = 4.5;
uniform vec4 u_vec4 = vec4(vec2(1.0, 2.0), 3.0, 4.0);
uniform ivec2 u_ivec2 = ivec2(-1, 2);
uniform uvec3 u_uvec3 = uvec3(1u, 2u, 3u);
uniform bvec2 u_bvec2 = bvec2(true, false);
uniform mat2 u_mat2 = mat2(1.0, 2.0, 3.0, 4.0);
uniform mat3 u_mat3 = mat3(2.0);
uniform mat4 u_mat4 = mat4(vec4(1.0, 0.0, 0.0, 0.0), vec4(0.0, 1.0, 0.0, 0.0), vec4(0.0, 0.0, 1.0, 0.0), vec4(5.0, 6.0, 7.0, 1.0));
uniform float u_neg = -2.5;
uniform vec2 u_neg_vec = -vec2(1.0, 2.0);
uniform vec3 u_from_const = base_color;
uniform float u_from_int = 3;
uniform vec2 u_vec2_from_ivec = ivec2(5, 6);
uniform vec4 u_splat_int = vec4(2);
uniform mat3 u_mat3_columns = mat3(vec3(1.0, 2.0, 3.0), vec3(4.0, 5.0, 6.0), vec3(7.0, 8.0, 9.0));
uniform float u_zero;
uniform vec3 u_zero_vec;
uniform Material u_material;
uniform Material u_materials[2];
uniform float u_weights[4];
uniform vec3 u_points[2];
uniform float u_last = 8.0;

const float EPSILON = 0.0001;

bool near(float a, float b) {
	return abs(a - b) < EPSILON;
}

bool near(vec2 a, vec2 b) {
	return all(lessThan(abs(a - b), vec2(EPSILON)));
}

bool near(vec3 a, vec3 b) {
	return all(lessThan(abs(a - b), vec3(EPSILON)));
}

bool near(vec4 a, vec4 b) {
	return all(lessThan(abs(a - b), vec4(EPSILON)));
}

uniform float u_shared = 0.5;
uniform vec2 u_vertex_only = vec2(0.125, 0.25);

in vec3 position;
in vec2 texcoord;
in vec4 color;

out vec2 uv;
out vec2 from_vertex;

void main() {
	uv = texcoord;
	from_vertex = u_vertex_only * 2.0 + vec2(u_shared);
	gl_Position = view_projection * vec4(position, 1.0);
}
