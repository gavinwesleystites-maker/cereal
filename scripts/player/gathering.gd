class_name Gathering
extends Node3D

## Chopping, mining and picking: what the player does to the things the world
## grows, and what they carry away from it.
##
## Whatever prop is nearest within reach is the one being worked on. Each kind
## wants the right tool - a tree an axe, a boulder a pickaxe, a berry bush
## nothing at all - and takes a number of swings, after which it comes apart
## into items. What came off it is recorded on the world, so a felled tree stays
## a stump while its forest still stands.
##
## This node sits under the player and finds the world above it, which is what
## lets the whole thing be left out of a scene that has no world in it.

signal gathered(summary: Dictionary)
signal inventory_changed

const ItemDB := preload("res://scripts/items/item_db.gd")
const WorldLibrary := preload("res://scripts/core/world_library.gd")
const GameState := preload("res://scripts/core/game_state.gd")

## How far the player can reach to work on something.
@export var reach := 3.6
## Seconds between swings, so holding the button does not fell a forest.
@export var swing_time := 0.4

## What the player is carrying.
var inventory: Inventory = Inventory.new()
var world: WildernessWorld
var player: Node3D
## What is being worked on right now, or empty. For the HUD to read out.
var target: Dictionary = {}
## Swings landed on a prop that is still standing, by "cell:id".
var _landed: Dictionary = {}
var _cooldown := 0.0
## Set on a world that is only a backdrop, so the menu cannot harvest anything.
var _inert := false


func _ready() -> void:
	player = get_parent() as Node3D
	world = _find_world()
	# The menu's backdrop is a world too, and its player carries this node. It
	# must not answer to input, and it must never save over a real world.
	_inert = world == null or world.settings_override != null
	if _inert:
		set_process_unhandled_input(false)
	target = {}
	_load()


func _exit_tree() -> void:
	_save()


## The world this player stands in, found by walking up rather than by a group:
## a child's _ready runs before its parent's, so nothing here can rely on the
## world having registered itself yet.
func _find_world() -> WildernessWorld:
	var node: Node = get_parent()
	while node != null:
		if node is WildernessWorld:
			return node
		node = node.get_parent()
	return null


func _process(delta: float) -> void:
	_cooldown = maxf(0.0, _cooldown - delta)
	if _inert:
		return
	_refresh_target()


func _unhandled_input(event: InputEvent) -> void:
	if _inert or not event.is_action_pressed("interact"):
		return
	get_viewport().set_input_as_handled()
	swing()


# --- working on something ---------------------------------------------------
func _refresh_target() -> void:
	target = world.nearest_prop(_hand(), reach, _look())


## Where the player is facing, level. The camera's pitch is ignored, because
## what is being worked on is decided by which way the player turned rather than
## by how far up or down they are looking.
func _look() -> Vector3:
	return -player.global_transform.basis.z


func _hand() -> Vector3:
	return player.global_position + Vector3.UP * 1.2


## What is being looked at, for the prompt: the name, whether it can be worked,
## and how far along it is.
func target_readout() -> Dictionary:
	if target.is_empty():
		return {}
	var info := ItemDB.node_info(target["species"], target["scale"])
	if info.is_empty():
		return {}
	var job: String = info[1]
	var power := inventory.tool_power(job) if job != "" else 1
	var landed := int(_landed.get(_key(target), 0))
	return {
		"name": info[0],
		"job": job,
		"power": power,
		"landed": landed,
		"hits": int(info[2]),
	}


## One swing at whatever is being worked on.
func swing() -> bool:
	if _cooldown > 0.0 or target.is_empty():
		return false
	var info := ItemDB.node_info(target["species"], target["scale"])
	if info.is_empty():
		return false
	var job: String = info[1]
	# Bare hands do a job that needs no tool. Anything else wants the right one.
	var power := 1
	if job != "":
		power = inventory.tool_power(job)
		if power <= 0:
			return false

	_cooldown = swing_time
	var key := _key(target)
	var landed := int(_landed.get(key, 0)) + power
	var hits := int(info[2])
	if landed < hits:
		_landed[key] = landed
		return true

	_landed.erase(key)
	var drops := _roll(info[3])
	# A tree is left as a stump and a berry bush as a bare bush; everything else
	# is simply gone.
	var leftover := "gone"
	if target["species"] in PropMeshes.TREES:
		leftover = "stump"
	elif target["species"] == "bush_red" or target["species"] == "bush_blue":
		leftover = "picked"
	world.harvest(target["cell"], int(target["id"]), leftover)
	_refresh_target()
	gathered.emit({"name": info[0], "drops": drops})
	return true


## Rolls one prop's drops. [param table] is [[item, least, most, chance], ...].
func _roll(table: Array) -> Dictionary:
	var drops: Dictionary = {}
	for entry in table:
		if randf() > float(entry[3]):
			continue
		var amount := randi_range(int(entry[1]), int(entry[2]))
		if amount > 0:
			drops[entry[0]] = int(drops.get(entry[0], 0)) + amount
	for item: String in drops:
		inventory.add(item, int(drops[item]))
	if not drops.is_empty():
		inventory_changed.emit()
	return drops


static func _key(prop: Dictionary) -> String:
	return "%d,%d:%d" % [prop["cell"].x, prop["cell"].y, prop["id"]]


# --- carrying it between sessions -------------------------------------------
func _harvest_file() -> String:
	var settings := GameState.active_world
	if _inert or settings == null or settings.id.is_empty():
		return ""
	return WorldLibrary.world_dir(settings.id).path_join("harvest.json")


func _save() -> void:
	var path := _harvest_file()
	if path.is_empty() or world == null:
		return
	var props: Dictionary = {}
	for cell: Vector2i in world.prop_state_by_cell().keys():
		props["%d,%d" % [cell.x, cell.y]] = world.prop_state(cell)
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return
	file.store_string(JSON.stringify({
		"inventory": inventory.counts,
		"props": props,
	}))


func _load() -> void:
	var path := _harvest_file()
	if path.is_empty():
		return
	if not FileAccess.file_exists(path):
		return
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return
	var parsed: Variant = JSON.parse_string(file.get_as_text())
	if not (parsed is Dictionary):
		return
	var data: Dictionary = parsed
	inventory.load_counts(data.get("inventory", {}))
	var props: Dictionary = {}
	for key: String in data.get("props", {}):
		var parts := key.split(",")
		if parts.size() == 2:
			props[Vector2i(int(parts[0]), int(parts[1]))] = data["props"][key]
	if world != null:
		world.import_prop_state(props)
	inventory_changed.emit()
