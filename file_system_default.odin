// Platforms that support OS API (file I/O etc) have some implementations in this file.
//
// Rational for a separate file: In the past `core:os` could be imported as long as the usages were
// behind `when` checks. But these days `core:os` will compile-time error on web targets. Therefore
// I put underscore-prefixed implementations of some procs in this file and `karl2d_no_fs.odin`.
#+build !js
#+build !freestanding
package karl2d

import "core:os"
import "log"
import "base:runtime"
import "core:io"
import "core:strings"

_ :: strings

read_entire_file :: proc(path: string, allocator: runtime.Allocator) -> ([]u8, bool) {
	when ODIN_PLATFORM_SUBTARGET == .Android {
		assets_path := strings.concatenate({"/android_asset/", path}, frame_allocator)
		asset_content, asset_err := os.read_entire_file(assets_path, allocator)

		if asset_err == nil {
			return asset_content, true
		}
	}

	content, err := os.read_entire_file(path, allocator)
	
	if err != nil {
		log.errorf("Failed reading file %v. Error: %v", path, err)
		return {}, false
	}

	return content, true
}

write_entire_file :: proc(path: string, data: []u8) -> bool {
	err := os.write_entire_file(path, data)

	if err != nil {
		log.errorf("Failed writing file %v. Error: %v", path, err)
		return false
	}

	return true
}

File :: os.File
File_Error :: os.Error

file_open :: proc(filename: string) -> (^File, File_Error) {
	when ODIN_PLATFORM_SUBTARGET == .Android {
		assets_path := strings.concatenate({"/android_asset/", filename}, frame_allocator)
		h, err := os.open(assets_path)

		if err == nil {
			return h, nil
		}
	}

	return os.open(filename)
}

file_read :: proc(f: ^File, p: []byte) -> (n: int, err: File_Error) {
	return os.read(f, p)
}

file_seek :: proc(f: ^File, offset: i64, whence: io.Seek_From) -> (ret: i64, err: File_Error) {
	return os.seek(f, offset, whence)
}

file_close :: proc(f: ^File) -> File_Error {
	return os.close(f)
}