#extension GL_ARB_separate_shader_objects : enable

precision highp float;
precision mediump int;

uniform highp mat4 view_projection;
uniform mediump float zero;

highp float scaled(in highp float x, const in float s) {
	return x * s;
}

void store(in float v, out highp float o, inout lowp float acc) {
	o = v;
	acc += v;
}

layout(location = 0) in highp vec3 position;
layout(location = 1) in mediump vec2 texcoord;
in lowp vec4 color;

smooth out highp vec2 uv;
flat out mediump int tag;

void main() {
	uv = texcoord;
	tag = 3;
	gl_Position = view_projection * vec4(position, 1.0);
}
