extends ColorRect

const SETUP := preload("res://scenes/art_review/automation_setup_art_review.tscn")

@onready var _tabs: TabContainer = $ArtTabs
@onready var _devices: Button = $ArtTabs/AutomationCollectionSamples/AutomationSetup
@onready var _blueprints: Button = $ArtTabs/BlueprintProductionSamples/CollectorCrafting


func _ready() -> void:
	_devices.pressed.connect(_open_setup.bind(_devices, "返回自动采集"))
	_blueprints.pressed.connect(_open_setup.bind(_blueprints, "返回图纸生产"))


func _open_setup(entry: Button, caption: String) -> void:
	var preview := SETUP.instantiate()
	preview.start_with_crafting = true
	preview.return_caption = caption
	_tabs.hide()
	add_child(preview)
	preview.get_node("Play").grab_focus()
	preview.exit_requested.connect(_close_setup.bind(preview, entry))


func _close_setup(preview: Control, entry: Button) -> void:
	preview.queue_free()
	_tabs.show()
	entry.grab_focus()
