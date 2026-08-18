@tool
## Downloads the two public Sidekick packages - the tool (base model, textures, UI)
## and the database - from Synty's public GitHub releases. Only these two are
## public; content packs (starter, species,
## outfits) are Synty Store downloads the user must import manually.
##
## Add to the tree, connect the signals, call start(). Files land in CACHE_DIR and
## the finished signal hands back their paths for the .unitypackage importer.
extends Node

signal progress(ratio: float, message: String)
signal finished(paths: PackedStringArray, error: String)

const RELEASE_BASE := "https://github.com/SyntyStudios/SidekicksToolRelease/releases/latest/download/"
const API_LATEST := "https://api.github.com/repos/SyntyStudios/SidekicksToolRelease/releases/latest"
const FILES: PackedStringArray = ["Sidekicks.unitypackage", "SidekicksDatabase.unitypackage"]
## Downloads cache inside the addon so re-runs reuse one canonical location and
## copies of the addon keep working; .gdignore hides it from the editor scanner
## and the addon's .gitignore keeps it out of git.
const CACHE_DIR := "res://addons/kickdot/downloads"

var _http: HTTPRequest = null
var _index := 0
var _paths := PackedStringArray()
var _done := false
var _version := ""


## The release tag of the last successful download ("" when never downloaded).
static func installed_version() -> String:
	var file := FileAccess.open(CACHE_DIR.path_join("version.txt"), FileAccess.READ)
	return file.get_line().strip_edges() if file != null else ""


func start() -> void:
	if not is_inside_tree():  # HTTPRequest children need the tree to run
		await tree_entered
	DirAccess.make_dir_recursive_absolute(CACHE_DIR)
	var gdignore := CACHE_DIR.path_join(".gdignore")
	if not FileAccess.file_exists(gdignore):
		var marker := FileAccess.open(gdignore, FileAccess.WRITE)
		if marker != null:
			marker.close()
	_index = 0
	_paths.clear()
	_fetch_version()


## Asks the GitHub API for the latest release tag. Failure is non-fatal - the
## download itself always targets "latest".
func _fetch_version() -> void:
	_http = HTTPRequest.new()
	_http.request_completed.connect(_on_version_completed)
	add_child(_http)
	progress.emit(0.0, "Checking latest release...")
	if _http.request(API_LATEST) != OK:
		_on_version_completed(HTTPRequest.RESULT_CANT_CONNECT, 0, PackedStringArray(), PackedByteArray())


func _on_version_completed(result: int, response_code: int, _headers: PackedStringArray,
		body: PackedByteArray) -> void:
	if _done:
		return
	if result == HTTPRequest.RESULT_SUCCESS and response_code == 200:
		var release: Variant = JSON.parse_string(body.get_string_from_utf8())
		if release is Dictionary:
			_version = str((release as Dictionary).get("tag_name", ""))
	_http.queue_free()
	_http = null
	_download_current()


func cancel() -> void:
	if _done:
		return
	if _http != null:
		_http.cancel_request()
	_finish(PackedStringArray(), "cancelled")


func _download_current() -> void:
	_http = HTTPRequest.new()
	_http.download_file = CACHE_DIR.path_join(FILES[_index])
	_http.request_completed.connect(_on_request_completed)
	add_child(_http)
	var error := _http.request(RELEASE_BASE + FILES[_index])
	if error != OK:
		_finish(PackedStringArray(), "could not start download of %s (%s)" % [FILES[_index], error_string(error)])
		return
	set_process(true)


func _process(_delta: float) -> void:
	if _http == null:
		set_process(false)
		return
	var downloaded := _http.get_downloaded_bytes()
	var total := _http.get_body_size()  # -1 when the server doesn't send a length
	var file_ratio := clampf(float(downloaded) / float(total), 0.0, 1.0) if total > 0 else 0.0
	progress.emit(
		(float(_index) + file_ratio) / float(FILES.size()),
		"Downloading %s (%d/%d) - %.1f MB" % [FILES[_index], _index + 1, FILES.size(),
			float(downloaded) / 1048576.0])


func _on_request_completed(result: int, response_code: int, _headers: PackedStringArray,
		_body: PackedByteArray) -> void:
	var file := FILES[_index]
	if result != HTTPRequest.RESULT_SUCCESS:
		_finish(PackedStringArray(), "download of %s failed (HTTPRequest result %d) - check your connection" % [file, result])
		return
	if response_code != 200:
		_finish(PackedStringArray(), "download of %s failed (HTTP %d)" % [file, response_code])
		return
	_paths.append(CACHE_DIR.path_join(file))
	_http.queue_free()
	_http = null
	_index += 1
	if _index < FILES.size():
		_download_current()
	else:
		var marker := FileAccess.open(CACHE_DIR.path_join("version.txt"), FileAccess.WRITE)
		if marker != null:
			marker.store_line(_version if not _version.is_empty() else "unknown")
			marker.close()
		_finish(_paths, "")


func _finish(paths: PackedStringArray, error: String) -> void:
	if _done:
		return
	_done = true
	set_process(false)
	if _http != null:
		_http.queue_free()
		_http = null
	finished.emit(paths, error)
