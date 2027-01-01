class_name Inventory
extends RefCounted

## What the player carries. Counts only, so adding an item needs no new code.

signal changed

const ItemDB := preload("res://scripts/items/item_db.gd")

var counts: Dictionary = {}


func count(id: String) -> int:
	if ItemDB.TAGS.has(id):
		var total := 0
		for member: String in ItemDB.TAGS[id]:
			total += count(member)
		return total
	return int(counts.get(id, 0))


func add(id: String, amount := 1) -> void:
	if amount <= 0:
		return
	counts[id] = count(id) + amount
	changed.emit()


## Takes [param amount] of an item or a "#tag". The caller checks there is enough.
func take(id: String, amount: int) -> void:
	var members: Array = ItemDB.TAGS.get(id, [id])
	for member: String in members:
		var used := mini(amount, int(counts.get(member, 0)))
		if used > 0:
			counts[member] = int(counts[member]) - used
			amount -= used
			if counts[member] <= 0:
				counts.erase(member)
	changed.emit()


## The strength of the best tool carried for a job, or 0 for none.
##
## A node that needs a job cannot be worked at all without one, so this answers
## both "may I?" and "how well?".
func tool_power(job: String) -> int:
	var best := 0
	for tool: String in ItemDB.TOOLS.get(job, {}):
		if count(tool) > 0:
			best = maxi(best, int(ItemDB.TOOLS[job][tool]))
	return best


func can_craft(recipe: Array) -> bool:
	if recipe[3] != "" and count(recipe[3]) < 1:
		return false
	for input: String in recipe[2]:
		if count(input) < int(recipe[2][input]):
			return false
	return true


func craft(recipe: Array) -> bool:
	if not can_craft(recipe):
		return false
	for input: String in recipe[2]:
		take(input, int(recipe[2][input]))
	add(recipe[0], int(recipe[1]))
	return true


## Restores saved counts. JSON hands numbers back as floats.
func load_counts(data: Dictionary) -> void:
	counts.clear()
	for id: String in data:
		if ItemDB.ITEMS.has(id) and int(data[id]) > 0:
			counts[id] = int(data[id])
	changed.emit()
