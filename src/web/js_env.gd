class_name JsEnv
extends RefCounted

## Guarded access to web-only browser APIs. Every JavaScriptBridge call in the
## project goes through here or WebBridge so headless/desktop runs stay safe.


static func is_web() -> bool:
	return OS.has_feature("web")


static func bridge() -> Variant:
	if not is_web():
		return null
	return JavaScriptBridge.get_interface("MimiBridge")


static func has_bridge() -> bool:
	return bridge() != null


static func eval(js: String, use_global_execution_context: bool = true) -> Variant:
	if not is_web():
		return null
	return JavaScriptBridge.eval(js, use_global_execution_context)


static func force_fs_sync() -> void:
	if is_web():
		JavaScriptBridge.force_fs_sync()


static func pwa_needs_update() -> bool:
	if not is_web():
		return false
	return JavaScriptBridge.pwa_needs_update()


static func pwa_update() -> void:
	if is_web():
		JavaScriptBridge.pwa_update()
