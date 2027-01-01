class_name ItemDb
extends RefCounted

## Every item, recipe and gatherable prop. Adding content means adding a row.

## id: [display name, swatch colour]
const ITEMS := {
	"oak_log": ["Oak log", "7a5a38"], "birch_log": ["Birch log", "d8d2bd"], "softwood_log": ["Softwood log", "9a6a3c"],
	"willow_log": ["Willow log", "8a7a50"], "maple_log": ["Maple log", "a5653a"], "aspen_log": ["Aspen log", "bcb89a"],
	"dry_wood": ["Dry wood", "8a8177"], "stick": ["Stick", "8b6a43"], "bark": ["Bark", "5a4331"],
	"birch_bark": ["Birch bark", "e6dfcb"], "resin": ["Pine resin", "d99a2b"], "pine_cone": ["Pine cone", "77522f"],
	"pine_needles": ["Pine needles", "3f6134"], "acorn": ["Acorn", "a9793a"], "leaves": ["Leaves", "5c8232"],
	"willow_withe": ["Willow withe", "a3a85a"], "maple_sap": ["Maple sap", "d9b566"], "plant_fiber": ["Plant fiber", "9bb056"],
	"raspberry": ["Raspberry", "b51f2e"], "blueberry": ["Blueberry", "3a4b8f"], "thorns": ["Thorns", "6f604c"],
	"tinder": ["Tinder", "b7a06f"], "stone": ["Stone", "7d7a73"], "flint": ["Flint", "3b3d42"], "clay": ["Clay", "a8684a"],
	"granite": ["Granite", "a88f87"], "iron_ore": ["Iron ore", "8c5438"], "copper_ore": ["Copper ore", "4f8f78"],
	"coal": ["Coal", "232326"], "plank": ["Plank", "b98f5c"], "cordage": ["Cordage", "b09a6a"],
	"flint_knife": ["Flint knife", "55585f"], "stone_axe": ["Stone axe", "8d8a82"], "stone_pickaxe": ["Stone pickaxe", "8d8a82"],
	"fire_starter": ["Fire starter", "c9803a"], "torch": ["Torch", "f0a63c"], "campfire": ["Campfire", "e0632c"],
	"charcoal": ["Charcoal", "3a3634"], "furnace": ["Furnace", "77685c"], "iron_ingot": ["Iron ingot", "aeb2b8"],
	"copper_ingot": ["Copper ingot", "c97a46"], "copper_nails": ["Copper nails", "d08a55"], "iron_axe": ["Iron axe", "c2c6cc"],
	"iron_pickaxe": ["Iron pickaxe", "c2c6cc"], "whetstone": ["Whetstone", "9a958e"], "trail_mix": ["Trail mix", "a2543a"],
	"maple_syrup": ["Maple syrup", "9c5416"], "basket": ["Willow basket", "b0934f"], "leaf_bed": ["Leaf bed", "6c7f38"],
	"thorn_hook": ["Thorn hook", "8d7a60"],
}

## "#name" in a recipe accepts any of these.
const TAGS := {
	"#log": ["oak_log", "birch_log", "softwood_log", "willow_log", "maple_log", "aspen_log", "dry_wood"],
	"#berry": ["raspberry", "blueberry"],
}

## What each tool is worth at the job it is for. A gatherable names the job it
## needs; these are the items that can do it, and what one swing lands. A job
## that is missing from here cannot be done at all.
const TOOLS := {
	"axe": {"stone_axe": 1, "iron_axe": 2},
	"pickaxe": {"stone_pickaxe": 1, "iron_pickaxe": 2},
}

## How a job reads in a prompt: "you need an axe".
const JOB_NAMES := {"axe": "an axe", "pickaxe": "a pickaxe"}

## [output, amount, {input: amount}, station item that must be owned]
const RECIPES := [
	["cordage", 1, {"plant_fiber": 3}, ""], ["cordage", 1, {"bark": 3}, ""], ["cordage", 1, {"willow_withe": 2}, ""],
	["plank", 4, {"#log": 1}, ""], ["stick", 3, {"plank": 1}, ""],
	["flint_knife", 1, {"flint": 1, "stick": 1, "cordage": 1}, ""],
	["stone_axe", 1, {"stone": 2, "stick": 2, "cordage": 1}, ""],
	["stone_pickaxe", 1, {"stone": 3, "stick": 2, "cordage": 1}, ""],
	["fire_starter", 1, {"tinder": 1, "pine_cone": 1, "leaves": 2}, ""],
	["torch", 1, {"stick": 1, "birch_bark": 1, "resin": 1}, ""],
	["campfire", 1, {"stone": 6, "#log": 2, "fire_starter": 1}, ""],
	["charcoal", 3, {"#log": 2}, "campfire"],
	["furnace", 1, {"stone": 10, "clay": 4, "granite": 2}, ""],
	["iron_ingot", 1, {"iron_ore": 2, "charcoal": 2}, "furnace"],
	["copper_ingot", 1, {"copper_ore": 2, "coal": 1}, "furnace"],
	["copper_nails", 8, {"copper_ingot": 1}, "furnace"],
	["whetstone", 1, {"granite": 1, "stone": 1}, ""],
	["iron_axe", 1, {"iron_ingot": 2, "stick": 2, "cordage": 2, "whetstone": 1}, "furnace"],
	["iron_pickaxe", 1, {"iron_ingot": 3, "stick": 2, "cordage": 2}, "furnace"],
	["trail_mix", 1, {"#berry": 3, "acorn": 2}, ""],
	["maple_syrup", 1, {"maple_sap": 3}, "campfire"],
	["basket", 1, {"willow_withe": 6}, ""],
	["leaf_bed", 1, {"leaves": 12, "plant_fiber": 4, "pine_needles": 4}, ""],
	["thorn_hook", 1, {"thorns": 1, "cordage": 1}, ""],
]

## Gatherables: name, tool needed ("" = bare hands), hit points, and drops as
## [item, min, max, chance].
const NODES := {
	"broadleaf": ["Tree", "axe", 5, [["oak_log", 2, 4, 1.0], ["stick", 1, 3, 1.0], ["bark", 1, 2, 0.8], ["leaves", 2, 5, 1.0]]],
	"oak": ["Oak", "axe", 7, [["oak_log", 3, 5, 1.0], ["stick", 2, 4, 1.0], ["bark", 1, 3, 0.9], ["acorn", 1, 4, 0.8], ["leaves", 3, 6, 1.0]]],
	"birch": ["Birch", "axe", 5, [["birch_log", 2, 4, 1.0], ["birch_bark", 2, 4, 1.0], ["stick", 1, 3, 1.0], ["leaves", 2, 4, 1.0]]],
	"pine": ["Pine", "axe", 6, [["softwood_log", 3, 5, 1.0], ["resin", 1, 2, 0.8], ["pine_cone", 1, 4, 0.9], ["pine_needles", 3, 6, 1.0], ["stick", 1, 2, 1.0]]],
	"spruce": ["Spruce", "axe", 6, [["softwood_log", 3, 4, 1.0], ["resin", 1, 2, 0.6], ["pine_cone", 1, 3, 0.7], ["pine_needles", 3, 7, 1.0], ["stick", 2, 4, 1.0]]],
	"willow": ["Willow", "axe", 6, [["willow_log", 2, 4, 1.0], ["willow_withe", 3, 6, 1.0], ["bark", 1, 3, 1.0]]],
	"maple": ["Maple", "axe", 6, [["maple_log", 2, 4, 1.0], ["maple_sap", 1, 3, 0.9], ["stick", 1, 3, 1.0], ["leaves", 3, 6, 1.0]]],
	"aspen": ["Aspen", "axe", 4, [["aspen_log", 2, 4, 1.0], ["bark", 1, 2, 0.9], ["stick", 1, 2, 1.0], ["leaves", 2, 4, 1.0]]],
	"dead_oak": ["Dead oak", "axe", 4, [["dry_wood", 2, 4, 1.0], ["stick", 3, 6, 1.0], ["tinder", 1, 3, 0.9]]],
	"dead_snag": ["Dead snag", "axe", 3, [["dry_wood", 2, 3, 1.0], ["tinder", 1, 3, 1.0], ["bark", 1, 2, 0.6]]],
	"bush_plain": ["Bush", "", 1, [["stick", 1, 2, 1.0], ["plant_fiber", 2, 4, 1.0], ["leaves", 1, 3, 1.0]]],
	"bush_red": ["Raspberry bush", "", 1, [["raspberry", 3, 7, 1.0]]],
	"bush_blue": ["Blueberry bush", "", 1, [["blueberry", 3, 8, 1.0]]],
	"bush_dead": ["Dead bush", "", 1, [["tinder", 1, 2, 1.0], ["stick", 1, 2, 0.9], ["thorns", 1, 2, 0.7]]],
	"rock": ["Rock", "pickaxe", 3, [["stone", 2, 4, 1.0], ["flint", 1, 2, 0.4], ["clay", 1, 2, 0.35]]],
	"boulder": ["Boulder", "pickaxe", 8, [["stone", 6, 10, 1.0], ["flint", 1, 3, 0.5], ["clay", 1, 3, 0.4]]],
	"boulder_granite": ["Granite boulder", "pickaxe", 9, [["stone", 3, 6, 1.0], ["granite", 3, 6, 1.0]]],
	"boulder_iron": ["Iron-streaked boulder", "pickaxe", 10, [["stone", 3, 5, 1.0], ["iron_ore", 2, 5, 1.0]]],
	"boulder_copper": ["Copper-stained boulder", "pickaxe", 10, [["stone", 3, 5, 1.0], ["copper_ore", 2, 5, 1.0]]],
	"boulder_coal": ["Coal seam boulder", "pickaxe", 8, [["stone", 3, 5, 1.0], ["coal", 3, 6, 1.0]]],
}

## A rock smaller than this scale can be picked up by hand.
const PEBBLE_SCALE := 0.95
const PEBBLE := ["Loose stone", "", 1, [["stone", 1, 2, 1.0], ["flint", 1, 1, 0.3]]]


static func item_name(id: String) -> String:
	if id.begins_with("#"):
		return "any " + id.substr(1)
	return ITEMS[id][0] if ITEMS.has(id) else id


static func item_color(id: String) -> Color:
	return Color(ITEMS[id][1]) if ITEMS.has(id) else Color.GRAY


static func node_info(species: String, scale: float) -> Array:
	if species == "rock" and scale < PEBBLE_SCALE:
		return PEBBLE
	return NODES.get(species, [])
