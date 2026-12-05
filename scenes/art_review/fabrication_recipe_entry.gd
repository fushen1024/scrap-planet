extends ColorRect

const RECIPE_REVIEW := preload("res://scenes/art_review/recipe_result_art_review.tscn")

@onready var _entry: Button = $RecipeResults


func _ready() -> void:
	_entry.pressed.connect(_open_recipe_results)


func _open_recipe_results() -> void:
	var review := RECIPE_REVIEW.instantiate()
	var tabs := get_parent() as TabContainer
	var host := tabs.get_parent() if tabs else self
	_entry.disabled = true
	if tabs:
		tabs.hide()
	host.add_child(review)
	review.get_node("State0").grab_focus()
	review.exit_requested.connect(_close_recipe_results.bind(review, tabs))


func _close_recipe_results(review: Control, tabs: TabContainer) -> void:
	review.queue_free()
	if tabs:
		tabs.show()
	_entry.disabled = false
	_entry.grab_focus()
