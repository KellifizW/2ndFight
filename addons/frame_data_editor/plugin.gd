@tool
extends EditorPlugin
## Frame Data Editor: dock panel for tweaking per-frame sprite values
## (scale / offset / rotation / flip) in data/json/{dav,den,woo}.json.
## Editor-only; nothing here is loaded by the exported game.

const DockScript := preload("res://addons/frame_data_editor/frame_data_dock.gd")

var _dock: Control


func _enter_tree() -> void:
	_dock = DockScript.new()
	_dock.name = "Frame Data"
	add_control_to_dock(DOCK_SLOT_RIGHT_UL, _dock)


func _exit_tree() -> void:
	if _dock:
		remove_control_from_docks(_dock)
		_dock.queue_free()
		_dock = null
