extends RefCounted

# The caller validates existing files for its schema before rotating them.
# Use same-directory renames without requiring POSIX replacement semantics.
# This is process-interruption recovery, not a disk-fsync promise.
static func save(config: ConfigFile, save_path: String, keep_backup := false) -> bool:
	var target := ProjectSettings.globalize_path(save_path)
	var temporary := target + ".tmp"
	var backup := target + ".bak"
	for section in config.get_sections():
		for key in config.get_section_keys(section):
			if not _finite(config.get_value(section, key)):
				return false
	var canonical := ConfigFile.new()
	if canonical.parse(config.encode_to_text()) != OK:
		return false
	for section in config.get_sections():
		for key in config.get_section_keys(section):
			if not _structure_preserved(config.get_value(section, key), canonical.get_value(section, key)):
				return false
	if config.save(temporary) != OK:
		return false
	var verified := ConfigFile.new()
	if verified.load(temporary) != OK or verified.get_sections() != canonical.get_sections():
		return false
	for section in canonical.get_sections():
		if verified.get_section_keys(section) != canonical.get_section_keys(section):
			return false
		for key in canonical.get_section_keys(section):
			if not _roundtrip_equal(canonical.get_value(section, key), verified.get_value(section, key)):
				return false
	# Complete an interrupted old-to-backup move before rotating again.
	if not FileAccess.file_exists(target) and FileAccess.file_exists(backup):
		if DirAccess.rename_absolute(backup, target) != OK:
			return false
	elif FileAccess.file_exists(target) and FileAccess.file_exists(backup):
		if DirAccess.remove_absolute(backup) != OK:
			return false
	var had_previous := FileAccess.file_exists(target)
	if had_previous and DirAccess.rename_absolute(target, backup) != OK:
		return false
	if DirAccess.rename_absolute(temporary, target) != OK:
		# If rollback itself fails, the committed file is still at .bak.
		if had_previous:
			DirAccess.rename_absolute(backup, target)
		return false
	if had_previous and not keep_backup:
		DirAccess.remove_absolute(backup)
	return true


# Compare decoded canonical data with decoded disk data, including types.
static func _roundtrip_equal(expected: Variant, actual: Variant) -> bool:
	if typeof(expected) != typeof(actual):
		return false
	if not _finite(expected) or not _finite(actual):
		return false
	if typeof(expected) == TYPE_ARRAY:
		if expected.size() != actual.size(): return false
		for i in expected.size():
			if not _roundtrip_equal(expected[i], actual[i]): return false
		return true
	if typeof(expected) == TYPE_DICTIONARY:
		if expected.size() != actual.size(): return false
		for key in expected:
			if not actual.has(key) or not _roundtrip_equal(expected[key], actual[key]): return false
		return true
	return expected == actual


static func _finite(value: Variant, depth := 0) -> bool:
	if depth > 64: return false
	match typeof(value):
		TYPE_FLOAT:
			return is_finite(value)
		TYPE_COLOR:
			return is_finite(value.r) and is_finite(value.g) and is_finite(value.b) and is_finite(value.a)
		TYPE_RECT2, TYPE_AABB:
			return _finite(value.position, depth + 1) and _finite(value.size, depth + 1)
		TYPE_TRANSFORM2D:
			return _finite(value.x, depth + 1) and _finite(value.y, depth + 1) and _finite(value.origin, depth + 1)
		TYPE_BASIS:
			return _finite(value.x, depth + 1) and _finite(value.y, depth + 1) and _finite(value.z, depth + 1)
		TYPE_TRANSFORM3D:
			return _finite(value.basis, depth + 1) and _finite(value.origin, depth + 1)
		TYPE_PROJECTION:
			return _finite(value.x, depth + 1) and _finite(value.y, depth + 1) and _finite(value.z, depth + 1) and _finite(value.w, depth + 1)
		TYPE_QUATERNION:
			return is_finite(value.x) and is_finite(value.y) and is_finite(value.z) and is_finite(value.w)
		TYPE_PLANE:
			return _finite(value.normal, depth + 1) and is_finite(value.d)
		TYPE_VECTOR2:
			return is_finite(value.x) and is_finite(value.y)
		TYPE_VECTOR3:
			return is_finite(value.x) and is_finite(value.y) and is_finite(value.z)
		TYPE_VECTOR4:
			return is_finite(value.x) and is_finite(value.y) and is_finite(value.z) and is_finite(value.w)
		TYPE_ARRAY, TYPE_PACKED_FLOAT32_ARRAY, TYPE_PACKED_FLOAT64_ARRAY, TYPE_PACKED_VECTOR2_ARRAY, TYPE_PACKED_VECTOR3_ARRAY, TYPE_PACKED_VECTOR4_ARRAY, TYPE_PACKED_COLOR_ARRAY:
			for item in value:
				if not _finite(item, depth + 1): return false
		TYPE_DICTIONARY:
			for key in value:
				if not _finite(key, depth + 1) or not _finite(value[key], depth + 1): return false
	return true


# Normalize each key independently so collapsed or reassigned entries cannot pass.
static func _structure_preserved(original: Variant, decoded: Variant, depth := 0) -> bool:
	if depth > 64: return false
	if typeof(original) != typeof(decoded): return false
	if typeof(original) == TYPE_ARRAY:
		if original.size() != decoded.size(): return false
		for i in original.size():
			if not _structure_preserved(original[i], decoded[i], depth + 1): return false
	elif typeof(original) == TYPE_DICTIONARY:
		if original.size() != decoded.size(): return false
		var seen := {}
		for key in original:
			var source := ConfigFile.new()
			source.set_value("key", "entry", {key: true})
			var normalized := ConfigFile.new()
			if normalized.parse(source.encode_to_text()) != OK: return false
			var mapping: Variant = normalized.get_value("key", "entry")
			if typeof(mapping) != TYPE_DICTIONARY or mapping.size() != 1: return false
			var mapped: Variant = mapping.keys()[0]
			if typeof(mapped) != typeof(key) or seen.has(mapped) or not decoded.has(mapped): return false
			if not _structure_preserved(key, mapped, depth + 1): return false
			seen[mapped] = true
			if not _structure_preserved(original[key], decoded[mapped], depth + 1): return false
	return true
