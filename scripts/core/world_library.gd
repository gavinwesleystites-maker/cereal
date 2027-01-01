extends RefCounted

## Owns the player's saved worlds on disk.
##
## Every world lives in its own folder under [code]user://worlds/<id>/[/code]
## holding [code]world.json[/code] (the [WorldSettings]) and an optional
## [code]thumbnail.png[/code]. Nothing here touches the project files, so worlds
## survive exports and updates.
##
## Entirely static: it is file access and queries, with no state that needs a
## lifetime, so there is nothing for a node or a singleton to hold.
##
## Reached by preloading the script rather than by a global class name:
##
## [codeblock]
## const WorldLibrary := preload("res://scripts/core/world_library.gd")
##
## var worlds := WorldLibrary.list_worlds()
## [/codeblock]
##
## Preloading resolves the script by path, so it works in any context - the
## editor, an export, a headless test - without depending on the project's
## class cache being up to date, which is what a [code]class_name[/code] needs.

const WORLD_FILE := "world.json"
const THUMB_FILE := "thumbnail.png"
const THUMB_SIZE := Vector2i(320, 200)
const DEFAULT_ROOT := "user://worlds"

## Where worlds are stored. Read-only in normal use; tests point it at their own
## temporary folder so they never touch the player's worlds.
static var root := DEFAULT_ROOT


static func ensure_root() -> void:
	if not DirAccess.dir_exists_absolute(root):
		DirAccess.make_dir_recursive_absolute(root)


static func world_dir(id: String) -> String:
	return root.path_join(id)


static func world_path(id: String) -> String:
	return world_dir(id).path_join(WORLD_FILE)


static func has_world(id: String) -> bool:
	return not id.is_empty() and FileAccess.file_exists(world_path(id))


## Every saved world, most recently played first.
static func list_worlds() -> Array[WorldSettings]:
	var out: Array[WorldSettings] = []
	var dir := DirAccess.open(root)
	if dir == null:
		return out
	dir.list_dir_begin()
	var entry: String = dir.get_next()
	while not entry.is_empty():
		if dir.current_is_dir() and not entry.begins_with("."):
			var settings := load_world(entry)
			if settings != null:
				out.append(settings)
		entry = dir.get_next()
	dir.list_dir_end()
	out.sort_custom(_sort_by_recency)
	return out


static func load_world(id: String) -> WorldSettings:
	var settings := WorldSettings.load_from(world_path(id))
	if settings == null:
		return null
	if settings.id.is_empty():
		settings.id = id
	return settings


## The world the Continue button should resume, or null when there is none.
static func most_recent_world() -> WorldSettings:
	var all: Array[WorldSettings] = list_worlds()
	return all[0] if not all.is_empty() else null


## Creates, names and saves a brand new world.
## [param base] lets the caller start from an existing world's dials.
static func create_world(world_name: String, base: WorldSettings = null) -> WorldSettings:
	ensure_root()
	var settings: WorldSettings = base.clone() if base != null else WorldSettings.new()
	settings.id = _unique_id(world_name)
	settings.world_name = world_name if not world_name.strip_edges().is_empty() else "New World"
	var now := int(Time.get_unix_time_from_system())
	settings.created_unix = now
	settings.modified_unix = now
	settings.last_played_unix = 0
	settings.play_seconds = 0.0
	save_world(settings)
	return settings


static func save_world(settings: WorldSettings) -> Error:
	if settings == null:
		return ERR_INVALID_PARAMETER
	if settings.id.is_empty():
		settings.id = _unique_id(settings.world_name)
	ensure_root()
	DirAccess.make_dir_recursive_absolute(world_dir(settings.id))
	settings.modified_unix = int(Time.get_unix_time_from_system())
	return settings.save_to(world_path(settings.id))


## Copies a world, its dials and its thumbnail under a new id.
static func duplicate_world(id: String) -> WorldSettings:
	var source := load_world(id)
	if source == null:
		return null
	var copy: WorldSettings = source.clone()
	copy.id = _unique_id(source.world_name)
	copy.world_name = "%s copy" % source.world_name
	copy.created_unix = int(Time.get_unix_time_from_system())
	copy.last_played_unix = 0
	copy.play_seconds = 0.0
	save_world(copy)
	var thumb := world_dir(id).path_join(THUMB_FILE)
	if FileAccess.file_exists(thumb):
		DirAccess.copy_absolute(thumb, world_dir(copy.id).path_join(THUMB_FILE))
	return copy


static func delete_world(id: String) -> bool:
	if not _is_managed(id):
		return false
	var dir := world_dir(id)
	var folder := DirAccess.open(dir)
	if folder != null:
		folder.list_dir_begin()
		var entry: String = folder.get_next()
		while not entry.is_empty():
			if not folder.current_is_dir():
				folder.remove(entry)
			entry = folder.get_next()
		folder.list_dir_end()
	return DirAccess.remove_absolute(dir) == OK


## Records that a world was opened, so the list can sort by recency.
static func mark_played(settings: WorldSettings, seconds := 0.0) -> void:
	if settings == null or settings.id.is_empty():
		return
	settings.last_played_unix = int(Time.get_unix_time_from_system())
	settings.play_seconds = maxf(settings.play_seconds, 0.0) + seconds
	save_world(settings)


static func save_thumbnail(id: String, image: Image) -> void:
	if image == null or not _is_managed(id):
		return
	DirAccess.make_dir_recursive_absolute(world_dir(id))
	image.resize(THUMB_SIZE.x, THUMB_SIZE.y, Image.INTERPOLATE_LANCZOS)
	image.save_png(world_dir(id).path_join(THUMB_FILE))


static func load_thumbnail(id: String) -> Texture2D:
	var path := world_dir(id).path_join(THUMB_FILE)
	if not FileAccess.file_exists(path):
		return null
	var image := Image.load_from_file(path)
	if image == null:
		return null
	return ImageTexture.create_from_image(image)


## Guards every destructive call to inside our own folder.
static func _is_managed(id: String) -> bool:
	if id.is_empty() or id.contains("/") or id.contains("\\") or id.begins_with("."):
		return false
	return has_world(id)


static func _unique_id(world_name: String) -> String:
	ensure_root()
	var slug := _slugify(world_name)
	var rng := RandomNumberGenerator.new()
	rng.randomize()
	for attempt in 64:
		var candidate := "%s-%04x" % [slug, rng.randi_range(0, 0xFFFF)]
		if not DirAccess.dir_exists_absolute(world_dir(candidate)):
			return candidate
	return "%s-%d" % [slug, Time.get_ticks_usec()]


static func _slugify(text: String) -> String:
	var out := ""
	for ch: String in text.to_lower():
		if (ch >= "a" and ch <= "z") or (ch >= "0" and ch <= "9"):
			out += ch
		elif ch == " " or ch == "-" or ch == "_":
			out += "-"
	while out.contains("--"):
		out = out.replace("--", "-")
	out = out.strip_edges().trim_prefix("-").trim_suffix("-")
	return out if not out.is_empty() else "world"


static func _sort_by_recency(a: WorldSettings, b: WorldSettings) -> bool:
	var a_key := maxi(a.last_played_unix, a.modified_unix)
	var b_key := maxi(b.last_played_unix, b.modified_unix)
	if a_key == b_key:
		return a.world_name.naturalnocasecmp_to(b.world_name) < 0
	return a_key > b_key
