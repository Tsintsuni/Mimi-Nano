extends RefCounted

## Attaches subtle focus/press feedback to ordinary Buttons without changing
## their classes. Press event names match the Sfx catalog.


static func attach(button: BaseButton, press_event: String = "accept") -> void:
	if button == null or button.has_meta("mimi_sfx_attached"):
		return
	button.set_meta("mimi_sfx_attached", true)
	button.focus_entered.connect(func() -> void: Sfx.play("move"))
	button.pressed.connect(func() -> void: Sfx.play(press_event))


static func attach_tree(root: Node, press_event: String = "accept") -> void:
	if root == null:
		return
	if root is BaseButton:
		attach(root as BaseButton, press_event)
	for child: Node in root.get_children():
		attach_tree(child, press_event)
