@tool
## Downloads the godot-sqlite GDExtension (MIT, by 2shady4u) from its GitHub release
## and installs it to res://addons/godot-sqlite - the location its .gdextension file
## hardcodes for the binaries, and the standard spot other addons expect. Also
## available manually from the Godot Asset Store.
##
## The editor must restart after installation for the extension to load; the dock
## handles that prompt.
extends Node

signal progress(ratio: float, message: String)
signal finished(error: String)

const RELEASE_ZIP := "https://github.com/2shady4u/godot-sqlite/releases/latest/download/addons.zip"
const ZIP_CACHE := "res://addons/kickdot/downloads/godot-sqlite-addons.zip"
const INSTALL_PREFIX := "addons/godot-sqlite/"  # entries to extract from the zip

var install_root := "res://"  # tests point this at a scratch directory

var _http: HTTPRequest = null
var _done := false


## True when the godot-sqlite GDExtension is loaded in this editor session.
static func is_installed() -> bool:
	return ClassDB.class_exists("SQLite")


func start() -> void:
	if not is_inside_tree():  # HTTPRequest children need the tree to run
		await tree_entered
	DirAccess.make_dir_recursive_absolute(ZIP_CACHE.get_base_dir())
	var gdignore := ZIP_CACHE.get_base_dir().path_join(".gdignore")
	if not FileAccess.file_exists(gdignore):
		var marker := FileAccess.open(gdignore, FileAccess.WRITE)
		if marker != null:
			marker.close()
	_http = HTTPRequest.new()
	_http.download_file = ZIP_CACHE
	_http.request_completed.connect(_on_request_completed)
	add_child(_http)
	if _http.request(RELEASE_ZIP) != OK:
		_finish("could not start the godot-sqlite download")
		return
	set_process(true)


func cancel() -> void:
	if _done:
		return
	if _http != null:
		_http.cancel_request()
	_finish("cancelled")


func _process(_delta: float) -> void:
	if _http == null:
		set_process(false)
		return
	var downloaded := _http.get_downloaded_bytes()
	var total := _http.get_body_size()
	var ratio := clampf(float(downloaded) / float(total), 0.0, 0.95) if total > 0 else 0.0
	progress.emit(ratio, "Downloading godot-sqlite - %.1f MB" % (float(downloaded) / 1048576.0))


func _on_request_completed(result: int, response_code: int, _headers: PackedStringArray,
		_body: PackedByteArray) -> void:
	set_process(false)
	if result != HTTPRequest.RESULT_SUCCESS:
		_finish("godot-sqlite download failed (HTTPRequest result %d) - check your connection" % result)
		return
	if response_code != 200:
		_finish("godot-sqlite download failed (HTTP %d)" % response_code)
		return
	progress.emit(0.95, "Installing godot-sqlite...")
	_finish(_extract())


## Unpacks the addon folder out of the release zip. Returns "" on success.
func _extract() -> String:
	var zip := ZIPReader.new()
	if zip.open(ZIP_CACHE) != OK:
		return "downloaded godot-sqlite archive could not be opened"
	var count := 0
	# Archive entry names are attacker-controlled data, and this archive carries native
	# libraries: resolve every destination and require it to stay inside the install
	# prefix, so "addons/godot-sqlite/../../project.godot" cannot be written.
	var allowed_root: String = install_root.path_join(INSTALL_PREFIX).simplify_path()
	if not allowed_root.ends_with("/"):
		allowed_root += "/"
	for entry in zip.get_files():
		if not entry.begins_with(INSTALL_PREFIX) or entry.ends_with("/"):
			continue
		var dest: String = install_root.path_join(entry).simplify_path()
		if not dest.begins_with(allowed_root):
			zip.close()
			return "archive entry '%s' points outside %s - refusing to install" % [entry, INSTALL_PREFIX]
		DirAccess.make_dir_recursive_absolute(dest.get_base_dir())
		var out := FileAccess.open(dest, FileAccess.WRITE)
		if out == null:
			zip.close()
			return "cannot write %s (%s)" % [dest, error_string(FileAccess.get_open_error())]
		out.store_buffer(zip.read_file(entry))
		out.close()
		count += 1
	zip.close()
	return "" if count > 0 else "no %s files found in the archive" % INSTALL_PREFIX


func _finish(error: String) -> void:
	if _done:
		return
	_done = true
	set_process(false)
	if _http != null:
		_http.queue_free()
		_http = null
	finished.emit(error)
