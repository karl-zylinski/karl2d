// Shows how to use `k2.Image` to create an image from several smaller images. The image is then
// uploaded to a GPU texture and drawn.
package karl2d_image_atlas_example

import k2 "../.."

ATLAS_WIDTH :: 48
PADDING :: 1
SCALE :: 8

atlas: k2.Texture
sprite_rects: []k2.Rect

init :: proc() {
	// Note that we run `k2.init` towards the end of this proc, but we use Image-related procs
	// before that. Procs that are only concerned with images may be used before `k2.init`.
	//
	// Note the usage of the temp alloator. We do not need the images loaded here after the final
	// atlas has been loaded into a texture.
	sprite_files := #load_directory("sprites")
	sprites := make([]k2.Image, len(sprite_files), context.temp_allocator)
	sprite_rects = make([]k2.Rect, len(sprite_files))

	for file, i in sprite_files {
		sprites[i] = k2.load_image_from_bytes(file.data, context.temp_allocator)
	}

	x := PADDING
	y := PADDING
	row_height := 0

	for sprite, i in sprites {
		if x + sprite.width + PADDING > ATLAS_WIDTH {
			x = PADDING
			y += row_height + PADDING
			row_height = 0
		}

		sprite_rects[i] = {f32(x), f32(y), f32(sprite.width), f32(sprite.height)}
		x += sprite.width + PADDING
		row_height = max(row_height, sprite.height)
	}

	atlas_image := k2.create_image(ATLAS_WIDTH, y + row_height + PADDING, context.temp_allocator)

	for sprite, i in sprites {
		k2.image_blit(atlas_image, {sprite_rects[i].x, sprite_rects[i].y}, sprite)
	}

	k2.init(1050, 470, "Karl2D Image Atlas")

	// We could NOT do this before `k2.init`. It does involve images, but also textures. And
	// textures need the Karl2D rendering backend to be available.
	atlas = k2.load_texture_from_image(atlas_image)
	
	k2.set_texture_filter(atlas, .Point)
}

step :: proc() -> bool {
	if !k2.update() {
		return false
	}

	k2.clear({33, 11, 11, 255})
	k2.set_camera({ zoom = k2.get_window_scale() })

	atlas_rect := k2.get_texture_rect(atlas)
	atlas_dest := k2.Rect {40, 40, atlas_rect.w*SCALE, atlas_rect.h*SCALE}
	
	k2.draw_rect(atlas_dest, {60, 30, 30, 255})
	k2.draw_texture_fit(atlas, atlas_rect, atlas_dest)
	k2.draw_text("Atlas", {40, atlas_dest.y + atlas_dest.h + 10}, 32, k2.WHITE)

	sprites_x := atlas_dest.x + atlas_dest.w + 80
	sprite_scale: f32 = SCALE/2
	x := sprites_x

	// Use sprite_rects to draw the individual images that we put into the atlas.
	for rect in sprite_rects {
		dest := k2.Rect {x, 200 - rect.h*sprite_scale, rect.w*sprite_scale, rect.h*sprite_scale}
		k2.draw_texture_fit(atlas, rect, dest)
		x += dest.w + 16
	}

	k2.draw_text("Sprites drawn from the atlas", {sprites_x, 220}, 32, k2.WHITE)
	k2.present()
	free_all(context.temp_allocator)
	return true
}

shutdown :: proc() {
	delete(sprite_rects)
	k2.shutdown()
}

main :: proc() {
	init()
	for step() {}
	shutdown()
}
