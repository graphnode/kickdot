@tool
## Extracts Synty Sidekick .unitypackage files directly into the project.
## A .unitypackage is a gzipped tar where each top-level folder is an asset
## GUID holding `asset` (the raw file bytes), `pathname` (the asset's Assets/... path)
## and optionally `preview.png`. Only engine-neutral Sidekick content is kept
## (fbx meshes, textures, .sk characters, the database, the user guide, and the
## face pose/cycle .anim clips that SKFacePoses parses); other Unity-only files
## (.cs, .prefab, .mat, .meta, plugins, demos) are skipped.
##
## Runs on a background thread. `progress` and `finished` are emitted deferred on the
## main thread. After `finished` (or after cancel()), call wait() before dropping the
## reference.
extends RefCounted

signal progress(ratio: float, message: String)
signal finished(summary: Dictionary)

## Unity packs nest everything under this folder; content outside it (e.g.
## SyntyPackageHelper) is never Sidekick asset data.
const ROOT_MARKER := "Assets/Synty/SidekickCharacters/"
const TAR_BLOCK := 512

var _thread: Thread = null
var _cancelled := false


## Starts importing the given .unitypackage files into dest_root (a res:// folder).
## Returns false if an import is already running or the thread failed to start.
func start(paths: PackedStringArray, dest_root: String) -> bool:
	if _thread != null:
		return false
	_cancelled = false
	_thread = Thread.new()
	if _thread.start(_run.bind(paths, dest_root)) != OK:
		_thread = null
		return false
	return true


## Requests the import stop at the next archive entry. `finished` still fires
## (with summary.cancelled = true).
func cancel() -> void:
	_cancelled = true


## Joins the worker thread. Call from the main thread after `finished`.
func wait() -> void:
	if _thread != null:
		_thread.wait_to_finish()
		_thread = null


# ---------------------------------------------------------------- worker thread

func _run(paths: PackedStringArray, dest_root: String) -> void:
	var summary := {
		"files": 0, "meshes": 0, "textures": 0, "characters": 0, "ui": 0,
		"docs": 0, "db": false, "base_model": false, "skipped": 0,
		"errors": [], "cancelled": false,
	}
	var ctx := { "done": 0, "total": 0, "index": 0, "count": paths.size(), "last_pct": -1 }
	for path in paths:
		var file := FileAccess.open(path, FileAccess.READ)
		if file != null:
			ctx.total += file.get_length()
	for i in paths.size():
		if _cancelled:
			break
		ctx.index = i
		var length := 0
		var sizer := FileAccess.open(paths[i], FileAccess.READ)
		if sizer != null:
			length = sizer.get_length()
		_import_package(paths[i], dest_root, summary, ctx)
		ctx.done += length
	summary.cancelled = _cancelled
	call_deferred("emit_signal", "finished", summary)


func _import_package(pkg_path: String, dest_root: String, summary: Dictionary, ctx: Dictionary) -> void:
	var file := FileAccess.open(pkg_path, FileAccess.READ)
	if file == null:
		summary.errors.append("Cannot open %s" % pkg_path)
		return
	var stream := TarGzStream.new(file)
	if stream.failed:
		summary.errors.append("Cannot start gzip decompression for %s" % pkg_path)
		return

	var dests := {}             # guid -> mapped dest path relative to dest_root ("" = skip)
	var pending_assets := {}    # guid -> PackedByteArray, asset seen before its pathname
	var pending_previews := {}  # guid -> PackedByteArray, preview seen before its pathname
	var longname := ""

	while not _cancelled:
		_report_progress(pkg_path, file, summary, ctx)
		var header := stream.read_exact(TAR_BLOCK)
		if header.size() < TAR_BLOCK:
			break
		var name := _cstr(header, 0, 100)
		if name.is_empty():
			break  # end-of-archive zero block
		var size := _parse_octal(header, 124, 12)
		var typeflag := header[156]
		var padded := (size + TAR_BLOCK - 1) & ~(TAR_BLOCK - 1)

		if typeflag == 0x4C:  # GNU long name: data block holds the next entry's name
			var data := stream.read_exact(padded)
			if data.size() < padded:
				break
			longname = _cstr(data, 0, size)
			continue
		var entry := longname
		longname = ""
		if entry.is_empty():
			entry = name
			var prefix := _cstr(header, 345, 155)  # ustar split-path prefix
			if not prefix.is_empty():
				entry = prefix + "/" + name
		if typeflag != 0x30 and typeflag != 0:  # not a regular file (dir, link, ...)
			if not stream.skip(padded):
				break
			continue

		var parts := entry.trim_prefix("./").split("/")
		if parts.size() != 2:
			if not stream.skip(padded):
				break
			continue
		var guid: String = parts[0]
		match parts[1]:
			"pathname":
				var data := stream.read_exact(padded)
				if data.size() < padded:
					break
				# First line is the path; some packers append a "00" second line.
				var text := data.slice(0, size).get_string_from_utf8()
				var dest := _map_unity_path(text.split("\n")[0].strip_edges())
				dests[guid] = dest
				if pending_assets.has(guid):
					_write_bytes(dest_root, dest, pending_assets[guid], summary)
					pending_assets.erase(guid)
				if pending_previews.has(guid):
					_write_preview(dest_root, dest, pending_previews[guid], summary)
					pending_previews.erase(guid)
			"asset":
				if dests.has(guid):
					if not _write_streamed(stream, dest_root, dests[guid], size, padded, summary):
						break
				else:
					# pathname not seen yet - buffer until it arrives
					var data := stream.read_exact(padded)
					if data.size() < padded:
						break
					pending_assets[guid] = data.slice(0, size)
			"preview.png":
				if dests.has(guid):
					if _wants_preview(dests[guid]):
						var data := stream.read_exact(padded)
						if data.size() < padded:
							break
						_write_preview(dest_root, dests[guid], data.slice(0, size), summary)
					elif not stream.skip(padded):
						break
				else:
					var data := stream.read_exact(padded)
					if data.size() < padded:
						break
					pending_previews[guid] = data.slice(0, size)
			_:  # asset.meta and anything else Unity-only
				if not stream.skip(padded):
					break
	if stream.failed:
		summary.errors.append("Corrupt or truncated package: %s" % pkg_path)


func _report_progress(pkg_path: String, file: FileAccess, summary: Dictionary, ctx: Dictionary) -> void:
	if ctx.total <= 0:
		return
	var pct := int(float(ctx.done + file.get_position()) * 100.0 / float(ctx.total))
	if pct == ctx.last_pct:
		return
	ctx.last_pct = pct
	var message := "Importing %s (%d/%d) - %d files" % \
		[pkg_path.get_file(), int(ctx.index) + 1, int(ctx.count), int(summary.files)]
	call_deferred("emit_signal", "progress", float(pct) / 100.0, message)


# ---------------------------------------------------------------- path mapping

## Maps a Unity Assets/... path to a path relative to the asset root, or "" to skip.
## The layout mirrors what the addon's scanners expect (see SKPartLibrary,
## SKDatabase, SKColorEngine, SKCharacterBuilder defaults).
func _map_unity_path(unity_path: String) -> String:
	if unity_path.contains(".."):
		return ""
	var idx := unity_path.find(ROOT_MARKER)
	if idx < 0:
		return ""
	var rel := unity_path.substr(idx + ROOT_MARKER.length())
	var ext := rel.get_extension().to_lower()
	if rel.begins_with("Resources/Meshes/") and ext == "fbx":
		return "meshes/" + rel.trim_prefix("Resources/Meshes/")
	if rel.begins_with("Resources/Textures/") and ext == "png":
		return "textures/" + rel.trim_prefix("Resources/Textures/")
	if rel.begins_with("Resources/UI/") and ext == "png":
		return "ui/" + rel.trim_prefix("Resources/UI/")
	if rel.begins_with("Database/") and ext == "db":
		return "db/side_kick_data.db"  # exact name SKDatabase.DEFAULT_DB_PATH expects
	if rel.begins_with("Characters/") and ext == "sk":
		return "characters/" + rel.get_file()
	if rel.begins_with("Documentation/") and ext == "pdf":
		return "docs/" + rel.get_file()
	# Unity-format face pose/cycle clips: not used by Godot directly, but SKFacePoses
	# parses them into the baked face animation library. Only the curated "A_" clips -
	# the folder also holds Synty leftovers (eyeL.anim, a dev scratch capture).
	if rel.begins_with("Animations/FacePoses/") and ext == "anim" and rel.get_file().begins_with("A_"):
		return "animations/face_poses/" + rel.get_file()
	if rel.begins_with("Animations/FaceCycles/") and ext == "anim" and rel.get_file().begins_with("A_"):
		return "animations/face_cycles/" + rel.get_file()
	# Body clips authored on the Sidekick rig itself: bone names match the character
	# skeleton, so they play with no retargeting - set the FBX to Import As: Animation
	# Library and drop it into an AnimationPlayer (demos/animations/README.md).
	if rel.begins_with("_Demos/Animations/BodyCycles/") and ext == "fbx" and rel.get_file().begins_with("A_"):
		return "animations/body_cycles/" + rel.get_file()
	return ""


## Editor thumbnails from the package are kept next to meshes and textures only
## (matches the layout the addon was developed against); elsewhere they are noise.
func _wants_preview(dest: String) -> bool:
	return dest.begins_with("meshes/") or dest.begins_with("textures/")


# ---------------------------------------------------------------- writing

func _write_bytes(dest_root: String, dest: String, bytes: PackedByteArray, summary: Dictionary) -> void:
	if dest.is_empty():
		summary.skipped += 1
		return
	var out := _open_dest(dest_root, dest, summary)
	if out == null:
		return
	out.store_buffer(bytes)
	out.close()
	_count(dest, summary)


## Streams a kept asset from the tar directly to disk (no full-file buffering).
## Returns false on stream failure.
func _write_streamed(stream: TarGzStream, dest_root: String, dest: String,
		size: int, padded: int, summary: Dictionary) -> bool:
	if dest.is_empty():
		summary.skipped += 1
		return stream.skip(padded)
	var out := _open_dest(dest_root, dest, summary)
	var remaining := size
	while remaining > 0:
		var data := stream.read_exact(mini(remaining, 1 << 16))
		if data.is_empty():
			if out != null:
				out.close()
			return false
		if out != null:
			out.store_buffer(data)
		remaining -= data.size()
	if out != null:
		out.close()
		_count(dest, summary)
	return stream.skip(padded - size)


func _write_preview(dest_root: String, dest: String, bytes: PackedByteArray, summary: Dictionary) -> void:
	if dest.is_empty() or not _wants_preview(dest):
		return
	var out := _open_dest(dest_root, dest + ".preview.png", summary)
	if out == null:
		return
	out.store_buffer(bytes)
	out.close()


func _open_dest(dest_root: String, dest: String, summary: Dictionary) -> FileAccess:
	var path := dest_root.path_join(dest)
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var out := FileAccess.open(path, FileAccess.WRITE)
	if out == null:
		summary.errors.append("Cannot write %s (%s)" % [path, error_string(FileAccess.get_open_error())])
	return out


func _count(dest: String, summary: Dictionary) -> void:
	summary.files += 1
	var category := dest.get_slice("/", 0)
	if category == "db":
		summary.db = true
	elif summary.has(category):
		summary[category] += 1
	if dest == "meshes/SK_BaseModel.fbx":
		summary.base_model = true


# ---------------------------------------------------------------- tar helpers

## Null-terminated string field of a tar header block.
static func _cstr(bytes: PackedByteArray, from: int, length: int) -> String:
	var end := from
	var limit := mini(from + length, bytes.size())
	while end < limit and bytes[end] != 0:
		end += 1
	return bytes.slice(from, end).get_string_from_utf8()


## Octal number field (leading spaces/NULs tolerated, as written by various packers).
static func _parse_octal(bytes: PackedByteArray, from: int, length: int) -> int:
	var value := 0
	var started := false
	for i in range(from, mini(from + length, bytes.size())):
		var c := bytes[i]
		if c >= 0x30 and c <= 0x37:
			value = value * 8 + (c - 0x30)
			started = true
		elif started:
			break
	return value


## Incremental gzip -> tar byte stream: feeds small compressed chunks through
## StreamPeerGZIP and serves exact-size reads. Chunks are kept small (4 KiB)
## because the ring buffer is fixed-size and deflate can expand ~1000:1 on
## pathological input; 4 KiB × 1032 always fits the 8 MiB buffer.
class TarGzStream:
	const FEED_CHUNK := 4096
	const BUFFER_SIZE := 1 << 23

	var failed := false
	var _file: FileAccess
	var _gz := StreamPeerGZIP.new()
	var _buf := PackedByteArray()
	var _pos := 0

	func _init(file: FileAccess) -> void:
		_file = file
		failed = _gz.start_decompression(false, BUFFER_SIZE) != OK

	## Returns exactly `count` bytes, or an empty array at end of stream / on error.
	func read_exact(count: int) -> PackedByteArray:
		while _buf.size() - _pos < count:
			if not _pump():
				return PackedByteArray()
		var out := _buf.slice(_pos, _pos + count)
		_pos += count
		if _pos >= (4 << 20):  # compact the consumed front periodically
			_buf = _buf.slice(_pos)
			_pos = 0
		return out

	## Consumes `count` bytes without keeping them.
	func skip(count: int) -> bool:
		while count > 0:
			var step := mini(count, 1 << 16)
			if read_exact(step).is_empty():
				return false
			count -= step
		return true

	## Moves more decompressed bytes into the buffer; false when exhausted.
	func _pump() -> bool:
		if failed:
			return false
		var available := _gz.get_available_bytes()
		if available > 0:
			var result: Array = _gz.get_partial_data(available)
			if result[0] != OK:
				failed = true
				return false
			_buf.append_array(result[1])
			return true
		if _file.get_position() >= _file.get_length():
			return false
		var chunk := _file.get_buffer(FEED_CHUNK)
		if chunk.is_empty():
			return false  # unexpected read end; treated as EOF
		if _gz.put_data(chunk) != OK:
			failed = true
			return false
		return true
