#define QUALITY 2
#define FEATURE_A
#define ZERO 0
#define TWICE(x) ((x) * 2)

#if QUALITY >= 2
#define R1 1
#else
#define R1 0
#endif

#if QUALITY == 1
#define R2 10
#elif QUALITY == 2
#define R2 20
#elif QUALITY == 2
#define R2 25
#else
#define R2 40
#endif

#if 0
this text is never compiled
#elif 0
neither is this
#else
#define R3 1
#endif

#if defined(FEATURE_A) && !defined(FEATURE_B)
#define R4 1
#else
#define R4 0
#endif

#if defined FEATURE_B || defined FEATURE_A
#define R5 1
#else
#define R5 0
#endif

#if UNDEFINED_NAME
#define R6 0
#else
#define R6 1
#endif

#if (1 + 2 * 3 == 7) && (8 >> 2 == 2) && (1 << 4 == 16) && (7 % 4 == 3) && (-1 < 0) && (0x10 == 16) && (~0 == -1) && ((5 & 3) == 1) && ((5 | 3) == 7) && ((5 ^ 3) == 6) && (10 / 3 == 3) && (2 != 3) && (3 <= 3) && (4 >= 5 || true) && !false
#define R7 1
#else
#define R7 0
#endif

#if TWICE(QUALITY) == 4 && (ZERO ? 0 : 1)
#define R8 1
#else
#define R8 0
#endif

#if 1
	#if 0
		#define R9 0
	#elif 1
		#ifdef FEATURE_A
			#define R9 1
		#else
			#define R9 0
		#endif
	#else
		#define R9 0
	#endif
#else
	#define R9 0
#endif

#if 0
	#if 1
		#define R10 0
	#elif 1
		#define R10 0
	#else
		#define R10 0
	#endif
#elif 1
	#define R10 1
#elif 1
	#define R10 0
#else
	#define R10 0
#endif

#if 1 // a comment after the condition
#define R11 1
#endif

#if QUALITY > 1 && \
	defined(FEATURE_A)
#define R12 1
#else
#define R12 0
#endif

#if (1 || 0 && 0) && (5 & 3 == 3) && (2 + 3 << 1 == 10) && (1 - 1 - 1 == -1) && (8 / 2 / 2 == 2) && !(4 >= 5 || 0)
#define R13 1
#else
#define R13 0
#endif

#if 1 - 1
#error This branch is never compiled
#endif

#pragma optimize(on)

uniform mat4 view_projection;

flat in int vertex_ok;

out vec4 final_color;

void main() {
	bool ok = R1 == 1 && R2 == 20 && R3 == 1 && R4 == 1 && R5 == 1 && R6 == 1;
	ok = ok && R7 == 1 && R8 == 1 && R9 == 1 && R10 == 1 && R11 == 1 && R12 == 1 && R13 == 1;
	ok = ok && vertex_ok == 1;

#if QUALITY == 2
	bool in_body = true;
#else
	bool in_body = false;
#endif

	final_color = ok && in_body ? vec4(0.0, 1.0, 0.0, 1.0) : vec4(1.0, 0.0, 0.0, 1.0);
}
