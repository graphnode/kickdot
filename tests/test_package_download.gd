## End-to-end test of the one-click setup path: downloads the public Sidekick
## tool + database packages from Synty's GitHub releases, then feeds them through
## the .unitypackage importer. Needs network access. Run headless:
##   godot --headless -s tests/test_package_download.gd
extends SceneTree

const SKPackageDownloader := preload("res://addons/kickdot/editor/sk_package_downloader.gd")
const SKUnitypackageImporter := preload("res://addons/kickdot/editor/sk_unitypackage_importer.gd")

const DEST := "user://test_package_download"
const TIMEOUT_MSEC := 180 * 1000

var _downloader: SKPackageDownloader
var _importer: SKUnitypackageImporter
var _started_msec := 0
var _failures := 0


func _init() -> void:
	_started_msec = Time.get_ticks_msec()
	process_frame.connect(_on_frame)
	_downloader = SKPackageDownloader.new()
	root.add_child(_downloader)
	_downloader.finished.connect(_on_download_finished)
	_downloader.start()


func _on_frame() -> void:
	if Time.get_ticks_msec() - _started_msec > TIMEOUT_MSEC:
		print("FAIL: timed out")
		quit(1)


func _on_download_finished(paths: PackedStringArray, error: String) -> void:
	_check(error.is_empty(), "download finished without error (got '%s')" % error)
	_check(paths.size() == 2, "two packages downloaded (got %d)" % paths.size())
	for path in paths:
		var size := 0
		var file := FileAccess.open(path, FileAccess.READ)
		if file != null:
			size = file.get_length()
		_check(size > 100 * 1024, "%s is plausibly sized (%d bytes)" % [path.get_file(), size])
	var release := SKPackageDownloader.installed_version()
	_check(not release.is_empty(), "release version recorded ('%s')" % release)
	if _failures > 0:
		print("FAIL: %d checks failed" % _failures)
		quit(1)
		return
	_importer = SKUnitypackageImporter.new()
	_importer.finished.connect(_on_import_finished)
	if not _importer.start(paths, DEST):
		print("FAIL: importer did not start")
		quit(1)


func _on_import_finished(summary: Dictionary) -> void:
	_importer.wait()
	print("summary: %s" % str(summary))
	_check((summary.errors as Array).is_empty(), "no import errors")
	_check(summary.db, "database imported")
	_check(summary.base_model, "base model imported")
	_check(FileAccess.file_exists(DEST + "/db/side_kick_data.db"), "side_kick_data.db present")
	_check(FileAccess.file_exists(DEST + "/meshes/SK_BaseModel.fbx"), "SK_BaseModel.fbx present")
	_check(FileAccess.file_exists(DEST + "/textures/T_ColorMap.png"), "palette texture present")
	print("PASS" if _failures == 0 else "FAIL: %d checks failed" % _failures)
	quit(0 if _failures == 0 else 1)


func _check(ok: bool, what: String) -> void:
	if not ok:
		_failures += 1
	print("  %s %s" % ["ok " if ok else "FAIL", what])
