class_name WorldSettings
extends Resource

## Every dial for one procedurally generated wilderness world.
##
## A WorldSettings is the single source of truth for a world: its identity, its
## terrain shape, its plants and its colours. The world generator reads nothing
## else, so editing these values is all it takes to change a world.
##
## Persistence goes through [WorldLibrary], which writes [method to_dict] as
## JSON. Serialisation walks the exported properties below, so adding a new dial
## here automatically saves, loads, clones and shows up in the world editor.


# --- identity ---------------------------------------------------------------
@export_group("Identity")
## Stable folder-safe key. Set by WorldLibrary when the world is first saved.
@export var id: String = ""
## What the player sees on the world list.
@export var world_name: String = "New World"
## Any int works; the same seed always rebuilds the same landscape.
@export var world_seed: int = 0
@export_multiline var description: String = ""

# --- bookkeeping ------------------------------------------------------------
@export_group("Times")
@export var created_unix: int = 0
@export var modified_unix: int = 0
@export var last_played_unix: int = 0
@export var play_seconds: float = 0.0

# --- land -------------------------------------------------------------------
@export_group("Land")
## Height of the rolling hills that cover most of the world.
@export_range(0.0, 40.0, 0.5) var hill_height: float = 11.0
## Peak height of the mountain ranges.
@export_range(0.0, 220.0, 1.0) var mountain_height: float = 120.0
## How much of the land the mountains take up.
@export_range(0.0, 1.0, 0.01) var mountain_amount: float = 0.45
## How much of the land is lake.
@export_range(0.0, 1.0, 0.01) var lake_amount: float = 0.22
## Half-width of the winding rivers, in noise units.
@export_range(0.005, 0.12, 0.001) var river_width: float = 0.032
## Half-width of the smaller streams that feed the rivers.
@export_range(0.005, 0.12, 0.001) var stream_width: float = 0.05
## Shifts the whole world warmer (1) or frozen (0).
@export_range(0.0, 1.0, 0.01) var temperature_bias: float = 0.48
## Shifts the whole world wetter (1) or barren (0).
@export_range(0.0, 1.0, 0.01) var moisture_bias: float = 0.6
## Sea level. Land below this is underwater.
@export_range(-12.0, 12.0, 0.5) var water_level: float = 0.0

# --- plants -----------------------------------------------------------------
@export_group("Plants and rocks")
## How much of the temperate land is forest rather than open plains.
@export_range(0.0, 1.0, 0.01) var forest_amount: float = 0.45
## Tree chance per scatter point inside a forest.
@export_range(0.0, 1.0, 0.01) var forest_tree_density: float = 0.6
## Tree chance per scatter point out on the plains.
@export_range(0.0, 1.0, 0.01) var plains_tree_density: float = 0.02
## Multiplies every tree, bush and rock size.
@export_range(0.4, 2.0, 0.05) var tree_size: float = 1.0
## Bushes per scatter point on ground that can grow them.
@export_range(0.0, 1.0, 0.01) var bush_density: float = 0.16
## Rocks per scatter point on steep ground.
@export_range(0.0, 1.0, 0.01) var rock_density: float = 0.3
## Grass clumps per square metre on the most fertile ground. This is a ceiling,
## not an average: the field thins them out everywhere that grows less well.
@export_range(0.0, 6.0, 0.05) var grass_density: float = 2.2

# --- render -----------------------------------------------------------------
@export_group("Rendering")
## Chunks loaded around the player, each way. Cost grows with the square.
@export_range(2, 12, 1) var view_distance: int = 6
## Chunks around the player that get solid ground collision.
@export_range(0, 4, 1) var physics_radius: int = 2
## Grass streams on its own 16-unit grid, this many cells out from the player.
## Cost grows with the square, and it is the most expensive thing here.
@export_range(0, 14, 1) var grass_field_radius: int = 5
## Distance at which grass swaps from clumped blades to a single flat card.
@export_range(8.0, 90.0, 1.0) var grass_near_distance: float = 34.0
## Distance at which grass fades out completely.
@export_range(20.0, 160.0, 5.0) var grass_draw_distance: float = 75.0
## Distance at which a tree swaps from its model to a billboard.
@export_range(40.0, 400.0, 5.0) var tree_billboard_distance: float = 150.0
## Distance at which trees fade out, so the horizon stays cheap.
@export_range(80.0, 600.0, 10.0) var tree_draw_distance: float = 320.0
## Exponential fog thickness. Higher hides the horizon sooner.
@export_range(0.0, 0.02, 0.0005) var fog_density: float = 0.0026

# --- colours ----------------------------------------------------------------
@export_group("Colours")
@export var grass_lush: Color = Color("578f36")
@export var grass_dry: Color = Color("9c9550")
## Exposed earth, on slopes and where the grass has worn through.
@export var dirt: Color = Color("5a4630")
@export var sand: Color = Color("d6c48a")
@export var rock: Color = Color("79766f")
@export var snow: Color = Color("eef3f7")
@export var water_shallow: Color = Color("3d8fa8")
@export var water_deep: Color = Color("123c52")
@export var foam: Color = Color("dff2f5")
## Height at which permanent snow starts.
@export_range(0.0, 160.0, 1.0) var snow_line: float = 52.0
## Tint applied to every leaf and blade of grass.
@export var foliage_tint: Color = Color("ffffff")


func _init() -> void:
	if created_unix == 0:
		created_unix = int(Time.get_unix_time_from_system())
		modified_unix = created_unix
	if world_seed == 0:
		randomize_seed()


## Gives the world a fresh landscape without touching its name or times.
func randomize_seed() -> void:
	world_seed = randi_range(1, 2147483646)


## A copy the editor can mutate without touching the saved original.
func clone() -> WorldSettings:
	var copy: WorldSettings = duplicate(true)
	if copy.play_seconds < 0.0:
		copy.play_seconds = 0.0
	return copy


## One line describing the landscape, for the world list and the editor header.
func biome_summary() -> String:
	var parts: PackedStringArray = []
	if mountain_amount > 0.62:
		parts.append("Mountainous")
	elif mountain_amount > 0.28:
		parts.append("Hilly")
	else:
		parts.append("Flat")
	if lake_amount > 0.55:
		parts.append("Lakelands")
	elif lake_amount > 0.2:
		parts.append("Lakes")
	if temperature_bias < 0.33:
		parts.append("Frozen")
	elif temperature_bias > 0.72:
		parts.append("Scorched")
	if moisture_bias < 0.3:
		parts.append("Arid")
	elif moisture_bias > 0.7:
		parts.append("Lush")
	if forest_amount > 0.66:
		parts.append("Deep forest")
	elif forest_amount > 0.33:
		parts.append("Forested")
	else:
		parts.append("Open plains")
	return " · ".join(parts)


## Seed shown the way the player typed it, or generated for them.
func seed_label() -> String:
	return str(world_seed)


# --- serialisation ----------------------------------------------------------
# Values are walked from the exported property list, so a new @export above is
# saved, loaded and cloned with no further wiring. Only the handful of Variant
# types JSON cannot carry natively need encoding.

const _SKIP_PROPS: PackedStringArray = [
	"resource_name",
	"resource_path",
	"resource_local_to_scene",
	"resource_scene_unique_id",
	"script",
]


func to_dict() -> Dictionary:
	var out: Dictionary = {}
	for prop: Dictionary in get_property_list():
		if not (prop.usage & PROPERTY_USAGE_SCRIPT_VARIABLE):
			continue
		if not (prop.usage & PROPERTY_USAGE_STORAGE):
			continue
		var prop_name: String = prop.name
		if prop_name in _SKIP_PROPS or prop_name.begins_with("_"):
			continue
		out[prop_name] = _encode(get(prop_name))
	return out


func from_dict(data: Dictionary) -> void:
	var types: Dictionary = {}
	for prop: Dictionary in get_property_list():
		types[prop.name] = prop.type
	for key: String in data:
		set(key, _decode(data[key], int(types.get(key, TYPE_NIL))))


func save_to(path: String) -> Error:
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return FileAccess.get_open_error()
	file.store_string(JSON.stringify(to_dict(), "  "))
	return OK


static func load_from(path: String) -> WorldSettings:
	if not FileAccess.file_exists(path):
		return null
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return null
	var parsed: Variant = JSON.parse_string(file.get_as_text())
	if typeof(parsed) != TYPE_DICTIONARY:
		return null
	var settings := WorldSettings.new()
	settings.from_dict(parsed)
	return settings


static func _encode(value: Variant) -> Variant:
	match typeof(value):
		TYPE_COLOR:
			# Stored as floats rather than as hex so a colour chosen with the
			# editor's picker comes back exactly as it was set, instead of
			# rounded to the nearest 8-bit step.
			var color := value as Color
			return {"$color": [color.r, color.g, color.b, color.a]}
		TYPE_VECTOR2:
			return {"$vec2": [(value as Vector2).x, (value as Vector2).y]}
		TYPE_VECTOR3:
			return {"$vec3": [(value as Vector3).x, (value as Vector3).y, (value as Vector3).z]}
		TYPE_VECTOR2I:
			return {"$vec2i": [(value as Vector2i).x, (value as Vector2i).y]}
		TYPE_VECTOR3I:
			return {"$vec3i": [(value as Vector3i).x, (value as Vector3i).y, (value as Vector3i).z]}
		TYPE_STRING_NAME:
			return String(value)
		_:
			return value


static func _decode(value: Variant, type: int) -> Variant:
	if value is Dictionary:
		var dict: Dictionary = value
		if dict.has("$color"):
			var stored: Variant = dict["$color"]
			# Older files stored colours as hex, so those still load.
			if stored is String:
				return Color.html(stored)
			var parts: Array = stored
			return Color(
				float(parts[0]), float(parts[1]), float(parts[2]),
				float(parts[3]) if parts.size() > 3 else 1.0
			)
		if dict.has("$vec2"):
			var v2: Array = dict["$vec2"]
			return Vector2(float(v2[0]), float(v2[1]))
		if dict.has("$vec3"):
			var v3: Array = dict["$vec3"]
			return Vector3(float(v3[0]), float(v3[1]), float(v3[2]))
		if dict.has("$vec2i"):
			var v2i: Array = dict["$vec2i"]
			return Vector2i(int(v2i[0]), int(v2i[1]))
		if dict.has("$vec3i"):
			var v3i: Array = dict["$vec3i"]
			return Vector3i(int(v3i[0]), int(v3i[1]), int(v3i[2]))
		return value
	match type:
		TYPE_INT:
			return int(value) if value is float or value is int else 0
		TYPE_FLOAT:
			return float(value) if value is float or value is int else 0.0
		TYPE_BOOL:
			return bool(value)
		TYPE_STRING:
			return String(value)
		TYPE_STRING_NAME:
			return StringName(value)
		_:
			return value
