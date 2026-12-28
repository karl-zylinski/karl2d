// Checks the queued and per-frame draw call counters. Run with
// -define:KARL2D_RENDER_BACKEND=nil -define:KARL2D_AUDIO_BACKEND=nil -define:ODIN_TEST_THREADS=1.
package karl2d_batch_state_test

import k2 "../.."
import "core:testing"

RECT_VERTEX_COUNT :: 6

setup :: proc() {
	k2.init(320, 240, "karl2d batch state test")
	k2.clear(k2.BLACK)
}

@(test)
queued_batch_counts_draw_calls_and_vertices :: proc(t: ^testing.T) {
	setup()
	defer k2.shutdown()

	k2.draw_rect({0, 0, 10, 10}, k2.RED)
	k2.draw_rect({20, 0, 10, 10}, k2.BLUE)

	queued := k2.get_batch_state()
	testing.expect_value(t, queued.draw_count, 1)
	testing.expect_value(t, queued.vertex_count, 2 * RECT_VERTEX_COUNT)

	k2.draw_current_batch()

	flushed := k2.get_batch_state()
	testing.expect_value(t, flushed.draw_count, 0)
	testing.expect_value(t, flushed.vertex_count, 0)
}

@(test)
frame_state_keeps_flushed_batches :: proc(t: ^testing.T) {
	setup()
	defer k2.shutdown()

	k2.draw_rect({0, 0, 10, 10}, k2.RED)
	k2.draw_current_batch()
	k2.draw_rect({20, 0, 10, 10}, k2.BLUE)

	frame := k2.get_frame_batch_state()
	testing.expect_value(t, frame.draw_count, 2)
	testing.expect_value(t, frame.vertex_count, 2 * RECT_VERTEX_COUNT)

	queued := k2.get_batch_state()
	testing.expect_value(t, queued.draw_count, 1)
	testing.expect_value(t, queued.vertex_count, RECT_VERTEX_COUNT)
}

@(test)
screen_clear_resets_frame_state :: proc(t: ^testing.T) {
	setup()
	defer k2.shutdown()

	k2.draw_rect({0, 0, 10, 10}, k2.RED)
	k2.draw_current_batch()

	k2.clear(k2.BLACK)

	frame := k2.get_frame_batch_state()
	testing.expect_value(t, frame.draw_count, 0)
	testing.expect_value(t, frame.vertex_count, 0)

	queued := k2.get_batch_state()
	testing.expect_value(t, queued.draw_count, 0)
	testing.expect_value(t, queued.vertex_count, 0)
}

@(test)
frame_reset_keeps_the_queued_batch :: proc(t: ^testing.T) {
	setup()
	defer k2.shutdown()

	k2.draw_rect({0, 0, 10, 10}, k2.RED)
	k2.draw_current_batch()
	k2.draw_rect({20, 0, 10, 10}, k2.BLUE)

	k2.reset_frame_batch_state()

	frame := k2.get_frame_batch_state()
	testing.expect_value(t, frame.draw_count, 1)
	testing.expect_value(t, frame.vertex_count, RECT_VERTEX_COUNT)

	k2.draw_current_batch()

	frame = k2.get_frame_batch_state()
	testing.expect_value(t, frame.draw_count, 1)
	testing.expect_value(t, frame.vertex_count, RECT_VERTEX_COUNT)
}

@(test)
render_target_clear_keeps_frame_state :: proc(t: ^testing.T) {
	setup()
	defer k2.shutdown()

	k2.draw_rect({0, 0, 10, 10}, k2.RED)
	k2.draw_current_batch()

	frame := k2.get_frame_batch_state()
	testing.expect_value(t, frame.draw_count, 1)
	testing.expect_value(t, frame.vertex_count, RECT_VERTEX_COUNT)

	render_texture, ok := k2.create_render_texture(64, 64)
	if !testing.expect(t, ok) {
		return
	}
	defer k2.destroy_render_texture(render_texture)

	k2.set_render_texture(render_texture)
	k2.clear(k2.BLACK)

	frame = k2.get_frame_batch_state()
	testing.expect_value(t, frame.draw_count, 1)
	testing.expect_value(t, frame.vertex_count, RECT_VERTEX_COUNT)

	k2.set_render_texture(nil)
	k2.clear(k2.BLACK)

	frame = k2.get_frame_batch_state()
	testing.expect_value(t, frame.draw_count, 0)
	testing.expect_value(t, frame.vertex_count, 0)
}
