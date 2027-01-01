extends SceneTree

## Command-line entry point for the test suite, so it can be run without any
## test framework installed:
##
##   godot --headless --path . -s res://tests/run_tests.gd
##
## Exits non-zero when a check fails, so it can gate a build or a commit hook.


func _init() -> void:
	var suite: GDScript = load("res://tests/world_tests.gd")
	var instance: RefCounted = suite.new()
	var failed: int = instance.call("run")
	quit(1 if failed > 0 else 0)
