// Downloads Android SDK things and Java
package karl2d_build_android_setup

import "base:runtime"
import "core:archive"
import _ "core:archive/tar"
import _ "core:archive/zip"
import "core:c"
import "core:crypto/legacy/sha1"
import "core:crypto/sha2"
import "core:encoding/hex"
import "core:encoding/json"
import "core:encoding/xml"
import "core:fmt"
import os "core:os"
import "core:strings"
import "core:time"
import curl "vendor:curl"

SDK_DIR :: #directory + "../sdk"
JDK_DIR_NAME :: "jdk"
ANDROID_INDEX_URL :: "https://dl.google.com/android/repository/repository2-3.xml"
ANDROID_DOWNLOAD_URL :: "https://dl.google.com/android/repository/"
JAVA_VERSION :: "21"
BUNDLETOOL_VERSION :: "1.18.3"
BUNDLETOOL_FILE_NAME :: "bundletool.jar"
BUNDLETOOL_URL ::
	"https://github.com/google/bundletool/releases/download/" + BUNDLETOOL_VERSION +
	"/bundletool-all-" + BUNDLETOOL_VERSION + ".jar"
BUNDLETOOL_SHA256 :: "a099cfa1543f55593bc2ed16a70a7c67fe54b1747bb7301f37fdfd6d91028e29"

ANDROID_PACKAGES :: [?]string {
	"platform-tools",
	"build-tools;37.0.0",
	"platforms;android-36",
	"ndk;30.0.16248370",
}

when ODIN_OS == .Windows {
	ANDROID_HOST_OS :: "windows"
	JAVA_OS :: "windows"
} else when ODIN_OS == .Darwin {
	ANDROID_HOST_OS :: "macosx"
	JAVA_OS :: "mac"
} else {
	ANDROID_HOST_OS :: "linux"
	JAVA_OS :: "linux"
}

JAVA_ARCH :: "aarch64" when ODIN_ARCH == .arm64 else "x64"

JAVA_INDEX_URL ::
	"https://api.adoptium.net/v3/assets/latest/" + JAVA_VERSION + "/hotspot" +
	"?image_type=jdk&vendor=eclipse&os=" + JAVA_OS + "&architecture=" + JAVA_ARCH

Package :: struct {
	dest_dir: string,
	url: string,
	checksum: string,
}

path_join :: proc(parts: []string) -> string {
	p, err := os.join_path(parts, allocator = context.allocator)
	fmt.ensuref(err == nil, "Failed joining path: %v", err)
	return p
}

Download :: struct {
	file: ^os.File,
	sha1_context: sha1.Context,
	sha256_context: sha2.Context_256,
	write_failed: bool,
	percent_shown: int,
}

download_write :: proc "c" (
	buffer: [^]byte,
	size: c.size_t,
	nitems: c.size_t,
	outstream: rawptr,
) -> c.size_t {
	context = runtime.default_context()
	download := (^Download)(outstream)
	data := buffer[:size * nitems]

	if _, write_err := os.write(download.file, data); write_err != nil {
		download.write_failed = true
		return curl.WRITEFUNC_ERROR
	}

	sha1.update(&download.sha1_context, data)
	sha2.update(&download.sha256_context, data)
	return size * nitems
}

download_progress :: proc "c" (
	clientp: rawptr,
	dltotal: curl.off_t,
	dlnow: curl.off_t,
	ultotal: curl.off_t,
	ulnow: curl.off_t,
) -> c.int {
	context = runtime.default_context()
	download := (^Download)(clientp)

	if dltotal <= 0 {
		return 0
	}

	percent := int(dlnow * 100 / dltotal)

	if percent != download.percent_shown {
		download.percent_shown = percent
		fmt.printf("\r    %v%% of %v MB", percent, dltotal / (1024 * 1024))
	}

	return 0
}

download_file :: proc(
	url: string,
	dest_path: string,
) -> (
	sha1_hex: string,
	sha256_hex: string,
	ok: bool,
) {
	file, open_err := os.open(dest_path, { .Write, .Create, .Trunc })

	if open_err != nil {
		fmt.eprintfln("Failed creating %v. Error: %v", dest_path, open_err)
		return
	}

	download := Download {
		file = file,
		percent_shown = -1,
	}

	sha1.init(&download.sha1_context)
	sha2.init_256(&download.sha256_context)

	handle := curl.easy_init()

	if handle == nil {
		fmt.eprintln("Failed starting curl")
		os.close(file)
		return
	}

	curl.easy_setopt(handle, .URL, strings.clone_to_cstring(url, context.temp_allocator))
	curl.easy_setopt(handle, .FOLLOWLOCATION, c.long(1))
	curl.easy_setopt(handle, .FAILONERROR, c.long(1))
	curl.easy_setopt(handle, .WRITEFUNCTION, download_write)
	curl.easy_setopt(handle, .WRITEDATA, &download)
	curl.easy_setopt(handle, .NOPROGRESS, c.long(0))
	curl.easy_setopt(handle, .XFERINFOFUNCTION, download_progress)
	curl.easy_setopt(handle, .XFERINFODATA, &download)

	perform_res := curl.easy_perform(handle)
	curl.easy_cleanup(handle)
	os.close(file)
	fmt.println()

	if perform_res != .E_OK {
		fmt.eprintfln("Failed downloading %v. curl error: %v", url, curl.easy_strerror(perform_res))
		return
	}

	sha1_digest: [sha1.DIGEST_SIZE]u8
	sha256_digest: [sha2.DIGEST_SIZE_256]u8
	sha1.final(&download.sha1_context, sha1_digest[:])
	sha2.final(&download.sha256_context, sha256_digest[:])
	sha1_hex = string(hex.encode(sha1_digest[:], context.allocator))
	sha256_hex = string(hex.encode(sha256_digest[:], context.allocator))
	return sha1_hex, sha256_hex, true
}

extract :: proc(archive_path: string, dest_dir: string) -> bool {
	a, open_err := archive.open(archive_path)

	if open_err != nil {
		fmt.eprintfln("Failed opening %v. Error: %v", archive_path, open_err)
		return false
	}

	defer archive.close(&a)
	extractor, extractor_err := archive.extractor_create(dest_dir)

	if extractor_err != nil {
		fmt.eprintfln("Failed creating %v. Error: %v", dest_dir, extractor_err)
		return false
	}

	defer archive.extractor_destroy(&extractor)
	it := archive.iterator_create(&a)
	defer archive.iterator_destroy(&it)

	for fi in archive.iterate(&it) {
		top_dir_end := strings.index(fi.path, "/")

		if top_dir_end == -1 || top_dir_end == len(fi.path) - 1 {
			continue
		}

		path := fi.path[top_dir_end + 1:]
		dest_path := path_join({dest_dir, path})

		if fi.type == .Symlink {
			if archive.check_member_path(path) != nil {
				fmt.eprintfln("Refusing to extract %v from %v", fi.path, archive_path)
				return false
			}

			link_target, link_err := archive.read_link(&it)

			if link_err != nil {
				fmt.eprintfln("Failed reading link %v. Error: %v", fi.path, link_err)
				return false
			}

			dest_parent, _ := os.split_path(dest_path)
			os.make_directory_all(dest_parent)

			if symlink_err := os.symlink(link_target, dest_path); symlink_err != nil {
				fmt.eprintfln("Failed creating symlink %v. Error: %v", dest_path, symlink_err)
				return false
			}

			continue
		}

		extract_err := archive.extract_current_to_dir(&extractor, &it, fi, path)

		if extract_err != nil {
			fmt.eprintfln(
				"Failed extracting %v from %v. Error: %v",
				fi.path,
				archive_path,
				extract_err,
			)

			return false
		}

		if fi.type == .Regular && fi.unix_mode & 0o111 != 0 {
			os.change_mode(dest_path, os.perm_number(int(fi.unix_mode & 0o777)))
		}
	}

	if path, iterate_err := archive.iterator_error(&it); iterate_err != nil {
		fmt.eprintfln("Failed reading %v in %v. Error: %v", path, archive_path, iterate_err)
		return false
	}

	return true
}

main :: proc() {
	sdk_dir, _ := os.clean_path(SDK_DIR, context.allocator)

	fmt.printfln(
		"This downloads the Android SDK, NDK, bundletool from Google, and a Java JDK (Eclipse " +
		"Temurin), into %v\n" +
		"By continuing you accept the Android SDK terms and licenses:\n" +
		"    https://developer.android.com/studio/terms\n" +
		"Continue? (y/N)",
		sdk_dir,
	)

	answer_buf: [16]u8
	answer_len, _ := os.read(os.stdin, answer_buf[:])
	answer := strings.trim_space(string(answer_buf[:max(answer_len, 0)]))

	if answer != "y" && answer != "Y" {
		fmt.println("Setup cancelled.")
		os.exit(1)
	}

	os.make_directory_all(sdk_dir)
	fmt.ensuref(os.is_directory(sdk_dir), "Failed creating %v", sdk_dir)
	curl.global_init(curl.GLOBAL_DEFAULT)

	packages: [dynamic]Package

	android_index_path := path_join({sdk_dir, "android_index.xml"})
	fmt.printfln("Downloading %v", ANDROID_INDEX_URL)

	if _, _, index_ok := download_file(ANDROID_INDEX_URL, android_index_path); !index_ok {
		os.exit(1)
	}

	android_index, android_index_err := xml.load_from_file(android_index_path)
	os.remove(android_index_path)

	fmt.ensuref(
		android_index_err == nil,
		"Failed reading the Android package index. Error: %v",
		android_index_err,
	)

	xml_text :: proc(doc: ^xml.Document, parent: xml.Element_ID, ident: string) -> string {
		child, child_found := xml.find_child_by_ident(doc, parent, ident)

		if !child_found || len(doc.elements[child].value) == 0 {
			return ""
		}

		text, _ := doc.elements[child].value[0].(string)
		return text
	}

	for android_package in ANDROID_PACKAGES {
		pkg: Package

		for &element, element_idx in android_index.elements {
			if element.ident != "remotePackage" {
				continue
			}

			element_id := xml.Element_ID(element_idx)
			path, _ := xml.find_attribute_val_by_key(android_index, element_id, "path")

			if path != android_package {
				continue
			}

			archives, archives_found := xml.find_child_by_ident(
				android_index,
				element_id,
				"archives",
			)

			if !archives_found {
				continue
			}

			for archive_idx := 0; pkg.url == ""; archive_idx += 1 {
				archive, archive_found := xml.find_child_by_ident(
					android_index,
					archives,
					"archive",
					archive_idx,
				)

				if !archive_found {
					break
				}

				host_os := xml_text(android_index, archive, "host-os")

				if host_os != "" && host_os != ANDROID_HOST_OS {
					continue
				}

				complete, complete_found := xml.find_child_by_ident(
					android_index,
					archive,
					"complete",
				)

				if !complete_found {
					continue
				}

				dest_dir, _ := strings.replace_all(android_package, ";", "/", context.allocator)

				pkg = {
					dest_dir = dest_dir,
					url = fmt.aprintf(
						"%v%v",
						ANDROID_DOWNLOAD_URL,
						xml_text(android_index, complete, "url"),
					),
					checksum = xml_text(android_index, complete, "checksum"),
				}
			}
		}

		fmt.ensuref(
			pkg.url != "",
			"Could not find %v for %v in the Android package index",
			android_package,
			ANDROID_HOST_OS,
		)

		append(&packages, pkg)
	}

	java_index_path := path_join({sdk_dir, "java_index.json"})
	fmt.printfln("Downloading %v", JAVA_INDEX_URL)

	if _, _, index_ok := download_file(JAVA_INDEX_URL, java_index_path); !index_ok {
		os.exit(1)
	}

	java_index_data, _ := os.read_entire_file(java_index_path, context.allocator)
	os.remove(java_index_path)
	java_index, _ := json.parse(java_index_data, allocator = context.allocator)
	java_assets, _ := java_index.(json.Array)

	fmt.ensuref(
		len(java_assets) > 0,
		"Could not find Java %v for %v %v in the Adoptium index",
		JAVA_VERSION,
		JAVA_OS,
		JAVA_ARCH,
	)

	java_asset, _ := java_assets[0].(json.Object)
	java_binary, _ := java_asset["binary"].(json.Object)
	java_package, _ := java_binary["package"].(json.Object)
	java_url, _ := java_package["link"].(json.String)
	java_checksum, _ := java_package["checksum"].(json.String)
	fmt.ensuref(java_url != "", "The Adoptium index has no download link for Java")

	append(&packages, Package {
		dest_dir = JDK_DIR_NAME,
		url = java_url,
		checksum = java_checksum,
	})

	for pkg in packages {
		dest_dir := path_join({sdk_dir, pkg.dest_dir})

		if os.is_directory(dest_dir) {
			fmt.printfln("%v is already there, skipping it", dest_dir)
			continue
		}

		archive_name := pkg.url[strings.last_index(pkg.url, "/") + 1:]
		archive_path := path_join({sdk_dir, archive_name})
		fmt.printfln("Downloading %v", pkg.url)
		sha1_hex, sha256_hex, download_ok := download_file(pkg.url, archive_path)

		if !download_ok {
			os.exit(1)
		}

		checksum := sha1_hex

		if len(pkg.checksum) == len(sha256_hex) {
			checksum = sha256_hex
		}

		if checksum != pkg.checksum {
			fmt.eprintfln(
				"%v has the wrong checksum. Expected %v, got %v.",
				archive_path,
				pkg.checksum,
				checksum,
			)

			os.exit(1)
		}

		dest_parent, _ := os.split_path(dest_dir)
		os.make_directory_all(dest_parent)
		unpack_dir := fmt.tprintf("%v_unpacking", dest_dir)
		os.remove_all(unpack_dir)
		fmt.printfln("Unpacking into %v", dest_dir)
		if !extract(archive_path, unpack_dir) {
			os.exit(1)
		}

		rename_err := os.rename(unpack_dir, dest_dir)

		for retry := 0; rename_err != nil && retry < 10; retry += 1 {
			time.sleep(time.Second)
			rename_err = os.rename(unpack_dir, dest_dir)
		}

		fmt.ensuref(rename_err == nil, "Failed creating %v. Error: %v", dest_dir, rename_err)
		os.remove(archive_path)
	}

	bundletool_path := path_join({sdk_dir, BUNDLETOOL_FILE_NAME})

	if os.is_file(bundletool_path) {
		fmt.printfln("%v is already there, skipping it", bundletool_path)
	} else {
		bundletool_tmp_path := fmt.tprintf("%v_downloading", bundletool_path)
		os.remove(bundletool_tmp_path)
		fmt.printfln("Downloading %v", BUNDLETOOL_URL)
		_, sha256_hex, download_ok := download_file(BUNDLETOOL_URL, bundletool_tmp_path)

		if !download_ok {
			os.remove(bundletool_tmp_path)
			os.exit(1)
		}

		if sha256_hex != BUNDLETOOL_SHA256 {
			os.remove(bundletool_tmp_path)
			fmt.eprintfln(
				"%v has the wrong checksum. Expected %v, got %v.",
				bundletool_tmp_path,
				BUNDLETOOL_SHA256,
				sha256_hex,
			)

			os.exit(1)
		}

		rename_err := os.rename(bundletool_tmp_path, bundletool_path)
		fmt.ensuref(rename_err == nil, "Failed creating %v. Error: %v", bundletool_path, rename_err)
	}

	curl.global_cleanup()

	keystore_path := path_join({sdk_dir, "debug.keystore"})

	if !os.exists(keystore_path) {
		fmt.printfln("Creating debug keystore %v", keystore_path)

		when ODIN_OS == .Darwin {
			keytool_path := path_join({sdk_dir, JDK_DIR_NAME, "Contents", "Home", "bin", "keytool"})
		} else {
			keytool_path := path_join({sdk_dir, JDK_DIR_NAME, "bin", "keytool"})
		}

		keytool_process, keytool_start_err := os.process_start({
			command = {
				keytool_path,
				"-genkeypair",
				"-keystore", keystore_path,
				"-storepass", "android",
				"-alias", "androiddebugkey",
				"-keypass", "android",
				"-keyalg", "RSA",
				"-keysize", "2048",
				"-validity", "10000",
				"-dname", "CN=Android Debug,O=Android,C=US",
			},
			stdout = os.stdout,
			stderr = os.stderr,
		})

		keytool_ok := keytool_start_err == nil

		if keytool_ok {
			keytool_state, keytool_wait_err := os.process_wait(keytool_process)
			keytool_ok = keytool_wait_err == nil && keytool_state.exit_code == 0
		}

		if !keytool_ok {
			fmt.eprintfln("Failed creating the debug keystore using %v", keytool_path)

			os.exit(1)
		}
	}

	fmt.printfln(
		"Setup done. The Android SDK and NDK are in %v. build_android will find them there.",
		sdk_dir,
	)
}
