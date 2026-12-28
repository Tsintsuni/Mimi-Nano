extends SceneTree

## Headless test entrypoint (no browser, no ROMs, no network).
## Run with: godot --headless --path . -s tests/run_tests.gd
## Loads the autoload-aware case script as a node once the tree is running so
## autoload globals (Config, Library, CoreOptions...) resolve at compile time.

func _initialize() -> void:
	_load_cases.call_deferred()


func _load_cases() -> void:
	var script: Script = load("res://tests/run_tests_case.gd")
	if script == null:
		printerr("FAIL: could not load tests/run_tests_case.gd")
		quit(1)
		return
	var node: Node = Node.new()
	node.name = "RunTests"
	node.set_script(script)
	root.add_child(node)
