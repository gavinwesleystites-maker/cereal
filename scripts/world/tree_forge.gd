class_name TreeForge
extends RefCounted

## Grows trees and bushes in code: tapered limbs and thousands of small leaves,
## fitted to the bounds of the model each one replaces.

# kind, bark, leaf, leaf size, crown base
const SPECIES := {
	"broadleaf": ["broad", Color(0.085, 0.06, 0.042), Color(0.065, 0.13, 0.028), 0.022, 0.35],
	"oak": ["broad", Color(0.075, 0.055, 0.038), Color(0.055, 0.11, 0.022), 0.022, 0.28],
	"maple": ["broad", Color(0.11, 0.085, 0.065), Color(0.085, 0.15, 0.025), 0.025, 0.32],
	"birch": ["broad", Color(0.55, 0.53, 0.47), Color(0.12, 0.2, 0.035), 0.018, 0.4],
	"aspen": ["broad", Color(0.34, 0.36, 0.27), Color(0.13, 0.19, 0.04), 0.018, 0.45],
	"willow": ["willow", Color(0.09, 0.07, 0.045), Color(0.12, 0.18, 0.045), 0.02, 0.35],
	"pine": ["conifer", Color(0.13, 0.065, 0.032), Color(0.028, 0.075, 0.03), 0.03, 0.4],
	"spruce": ["conifer", Color(0.07, 0.048, 0.035), Color(0.018, 0.058, 0.035), 0.028, 0.14],
	"dead_oak": ["dead", Color(0.16, 0.135, 0.11), Color.BLACK, 0.0, 0.3],
	"dead_snag": ["snag", Color(0.22, 0.2, 0.175), Color.BLACK, 0.0, 0.4],
	"bush_plain": ["bush", Color(0.08, 0.055, 0.035), Color(0.06, 0.125, 0.028), 0.045, 0.0],
	"bush_red": ["bush", Color(0.08, 0.055, 0.035), Color(0.055, 0.115, 0.028), 0.045, 0.0],
	"bush_blue": ["bush", Color(0.08, 0.055, 0.035), Color(0.045, 0.105, 0.045), 0.045, 0.0],
	"bush_dead": ["deadbush", Color(0.15, 0.12, 0.09), Color.BLACK, 0.0, 0.0],
}

var verts := PackedVector3Array()
var normals := PackedVector3Array()
var colors := PackedColorArray()
var rng := RandomNumberGenerator.new()


static func build(name: String, bounds: AABB) -> ArrayMesh:
	var forge := TreeForge.new()
	forge.rng.seed = hash(name)
	forge._grow(name)
	return forge._fit(bounds)


func _grow(name: String) -> void:
	var spec: Array = SPECIES[name]
	var kind: String = spec[0]
	var bark: Color = spec[1]
	var leaf: Color = spec[2]
	var size: float = spec[3]
	var base: float = spec[4]
	match kind:
		"conifer":
			_limb(Vector3.ZERO, Vector3(0, 0.98, 0), 0.028, 0.003, bark, 8)
			var count := 90
			for i in count:
				var t := float(i) / count
				var y := lerpf(base, 0.96, t)
				var reach := (1.0 - t) * 0.24 + 0.03
				var a := i * 2.4 + rng.randf() * 0.5
				var root := Vector3(0, y, 0)
				var tip := root + Vector3(cos(a) * reach, -reach * 0.28, sin(a) * reach)
				_limb(root, tip, 0.006 * (1.0 - t) + 0.002, 0.001, bark, 3)
				for j in 22:
					var p := root.lerp(tip, rng.randf_range(0.2, 1.05))
					_leaf(p + _jitter(0.018), size * 1.3, leaf, root, 0.35)
			for j in 30:
				_leaf(Vector3(0, rng.randf_range(0.92, 1.0), 0) + _jitter(0.02), size, leaf, Vector3(0, 0.9, 0), 0.4)
		"bush", "deadbush":
			for i in 11:
				var a := i * 2.4
				var out := Vector3(cos(a), 0, sin(a)) * rng.randf_range(0.15, 0.5)
				var tip := out + Vector3.UP * rng.randf_range(0.5, 0.95)
				_limb(out * 0.12, tip, 0.025, 0.005, bark, 4)
				for j in 3:
					var from := (out * 0.12).lerp(tip, rng.randf_range(0.35, 0.85))
					var end := from + _jitter(0.28)
					_limb(from, end, 0.009, 0.002, bark, 3)
					if kind == "bush":
						_cluster(end, 0.17, 45, size, leaf, Vector3(0, 0.4, 0))
				if kind == "bush":
					_cluster(tip, 0.18, 50, size, leaf, Vector3(0, 0.4, 0))
			if name == "bush_red" or name == "bush_blue":
				var berry := Color(0.3, 0.012, 0.012) if name == "bush_red" else Color(0.025, 0.045, 0.2)
				for i in 90:
					var dir := Vector3(rng.randfn(), absf(rng.randfn()), rng.randfn()).normalized()
					_berry(Vector3(0, 0.3, 0) + dir * rng.randf_range(0.48, 0.66), 0.022, berry)
		_:
			var dead := kind == "dead" or kind == "snag"
			var top := Vector3(rng.randf_range(-0.03, 0.03), 0.55 if kind == "snag" else 0.68, rng.randf_range(-0.03, 0.03))
			_limb(Vector3.ZERO, Vector3(0, 0.05, 0), 0.055, 0.036, bark, 10)
			_limb(Vector3(0, 0.05, 0), top, 0.036, 0.016, bark, 9)
			if kind == "snag":
				_limb(top, top + Vector3(0.02, 0.4, 0), 0.016, 0.006, bark, 6)
			var limbs := 5 if kind == "snag" else 11
			for i in limbs:
				var y := lerpf(base, top.y, float(i) / limbs)
				var root := Vector3(0, 0.05, 0).lerp(top, (y - 0.05) / (top.y - 0.05))
				var a := i * 2.4 + rng.randf() * 0.6
				var tip := root + Vector3(cos(a), 0, sin(a)) * rng.randf_range(0.14, 0.32)
				tip.y += rng.randf_range(0.08, 0.26)
				var mid := root.lerp(tip, 0.55) + _jitter(0.04)
				_limb(root, mid, 0.015, 0.008, bark, 5)
				_limb(mid, tip, 0.008, 0.002, bark, 4)
				for j in 3:
					var from := mid.lerp(tip, rng.randf() * 0.8)
					var end := from + _jitter(0.13) + Vector3.UP * 0.04
					_limb(from, end, 0.005, 0.001, bark, 3)
					if not dead:
						_crown(kind, end, size, leaf)
				if not dead:
					_crown(kind, tip, size, leaf)
			if not dead:
				for i in 5:
					_crown(kind, top + Vector3(0, 0.14, 0) + _jitter(0.13), size, leaf)


func _crown(kind: String, at: Vector3, size: float, leaf: Color) -> void:
	_cluster(at, 0.085, 34, size, leaf, Vector3(0, 0.6, 0))
	if kind == "willow":
		for s in 4:
			var p := at + _jitter(0.07)
			var drop := rng.randf_range(0.18, 0.42)
			for i in 14:
				_leaf(p + Vector3(0, -drop * i / 14.0, 0) + _jitter(0.008), size, leaf, Vector3(0, p.y, 0), 0.9)


func _jitter(r: float) -> Vector3:
	return Vector3(rng.randf_range(-r, r), rng.randf_range(-r, r), rng.randf_range(-r, r))


func _cluster(at: Vector3, radius: float, count: int, size: float, color: Color, heart: Vector3) -> void:
	# One shade per clump gives the crown depth.
	var shade := color * rng.randf_range(0.7, 1.35)
	for i in count:
		_leaf(at + _jitter(1.0).limit_length(1.0) * radius, size, shade, heart, 0.0)


## A small pointed leaf, lit as part of the crown around [param heart].
func _leaf(at: Vector3, size: float, color: Color, heart: Vector3, hang: float) -> void:
	var along := _jitter(1.0)
	along.y = lerpf(along.y, -1.5, hang)
	along = along.normalized()
	var side := along.cross(_jitter(1.0)).normalized() * size * 0.3
	var half := along * size * 0.6
	var n := ((at - heart).normalized() + Vector3.UP * 0.5).normalized()
	var col := color * rng.randf_range(0.8, 1.25)
	col.a = 1.0
	_tri(at - half, at + side, at + half, n, n, n, col)
	_tri(at - half, at + half, at - side, n, n, n, col)


func _berry(at: Vector3, r: float, color: Color) -> void:
	var around := [Vector3.RIGHT, Vector3.BACK, Vector3.LEFT, Vector3.FORWARD]
	for i in 4:
		var a: Vector3 = around[i]
		var b: Vector3 = around[(i + 1) % 4]
		for up: Vector3 in [Vector3.UP, Vector3.DOWN]:
			_tri(at + a * r, at + b * r, at + up * r, a, b, up, color)


func _limb(from: Vector3, to: Vector3, r0: float, r1: float, bark: Color, sides: int) -> void:
	var axis := (to - from).normalized()
	var u := axis.cross(Vector3.RIGHT if absf(axis.x) < 0.9 else Vector3.BACK).normalized()
	var v := axis.cross(u)
	for i in sides:
		var d0 := u * cos(TAU * i / sides) + v * sin(TAU * i / sides)
		var d1 := u * cos(TAU * (i + 1) / sides) + v * sin(TAU * (i + 1) / sides)
		# Streaks down the bark.
		var col := bark * (0.75 + 0.5 * absf(sin(i * 12.9 + from.y * 37.0)))
		col.a = 1.0
		_tri(from + d0 * r0, from + d1 * r0, to + d0 * r1, d0, d1, d0, col)
		_tri(from + d1 * r0, to + d1 * r1, to + d0 * r1, d1, d1, d0, col)


func _tri(a: Vector3, b: Vector3, c: Vector3, na: Vector3, nb: Vector3, nc: Vector3, col: Color) -> void:
	# Wind toward the normal, or two-sided shading would flip it.
	if (c - a).cross(b - a).dot(na + nb + nc) < 0.0:
		var p := b
		b = c
		c = p
		var n := nb
		nb = nc
		nc = n
	verts.append_array([a, b, c])
	normals.append_array([na, nb, nc])
	colors.append_array([col, col, col])


func _fit(bounds: AABB) -> ArrayMesh:
	var low := 0.0
	var high := 0.001
	var reach := 0.001
	for p in verts:
		high = maxf(high, p.y)
		reach = maxf(reach, maxf(absf(p.x), absf(p.z)))
	var wide := maxf(maxf(-bounds.position.x, bounds.end.x), maxf(-bounds.position.z, bounds.end.z))
	var scale := Vector3(wide / reach, (bounds.end.y - low) / high, wide / reach)
	for i in verts.size():
		verts[i] *= scale
	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_COLOR] = colors
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh
