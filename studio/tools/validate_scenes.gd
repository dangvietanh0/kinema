extends SceneTree
## Headless scene gate: exits 1 with a line per structural failure.

const SceneChecks = preload("res://tools/scene_checks.gd")


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var errors: Array[String] = SceneChecks.check_all()
	errors.append_array(await SceneChecks.check_all_layout())
	for error in errors:
		printerr("UI SCENE FAIL: " + error)
	if errors.is_empty():
		print("UI SCENE OK: all scenes valid")
	else:
		print("UI SCENE RESULT: %d failures" % errors.size())
	quit(1 if not errors.is_empty() else 0)
