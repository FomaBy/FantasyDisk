extends SceneTree

const ATOMIC := preload("res://scripts/atomic_config_file.gd")
const AUTOSAVE := preload("res://scripts/run_autosave.gd")
var errors: Array[String] = []

func check(condition: bool, message: String) -> void:
	if not condition:
		errors.append(message)

func _initialize() -> void:
	var value := snappedf(1.4, 0.1)
	var path := "user://atomic_float_roundtrip_test.cfg"
	var snapshot := {"sandbox_player_attack_speed_multiplier": value, "nested": [value, {"v": value}]}
	var saved := AUTOSAVE.save_run({"run_sandbox_snapshot": snapshot}, path)
	check(saved, "sandbox save failed")
	var loaded: Dictionary = AUTOSAVE.load_run(path)
	var reference := ConfigFile.new()
	reference.set_value("run", "snapshot", snapshot)
	var decoded := ConfigFile.new()
	check(decoded.parse(reference.encode_to_text()) == OK, "canonical parse failed")
	check(ATOMIC._roundtrip_equal(decoded.get_value("run", "snapshot"), loaded.get("run_sandbox_snapshot", {})), "snapshot mismatch")
	check(not ATOMIC._roundtrip_equal(value, 1.41), "material change accepted")
	check(not ATOMIC._roundtrip_equal(snapshot, {}), "missing data accepted")
	check(not ATOMIC._roundtrip_equal(1.0, 1), "type change accepted")
	check(not ATOMIC._roundtrip_equal([value], [1.5]), "nested change accepted")
	check(not ATOMIC._roundtrip_equal(INF, INF), "infinity accepted")
	check(not ATOMIC._roundtrip_equal(NAN, NAN), "NaN accepted")
	for sample in [60.215091705322266, -8.237229347229004]:
		var scalar_saved := AUTOSAVE.save_run({"sample": sample}, path)
		check(scalar_saved, "finite scalar rejected")
		var nested_saved := AUTOSAVE.save_run({"sample": {"nested": [sample]}}, path)
		check(nested_saved, "finite nested value rejected")
	check(not AUTOSAVE.save_run({"sample": Vector2(INF, 1.0)}, path), "nonfinite Vector2 accepted")
	check(not AUTOSAVE.save_run({"sample": PackedFloat64Array([INF])}, path), "nonfinite packed float accepted")
	var good_saved := AUTOSAVE.save_run({"sample": Color(0.1, 0.2, 0.3)}, path)
	check(good_saved, "finite compound rejected")
	var before := FileAccess.get_file_as_bytes(path)
	for bad in [Color(INF, 0, 0), Rect2(Vector2(INF, 0), Vector2.ONE), PackedColorArray([Color(NAN, 0, 0)]), Transform2D(0.0, Vector2(INF, 0))]:
		var invalid_saved := AUTOSAVE.save_run({"sample": {"nested": [bad]}}, path)
		check(not invalid_saved, "nonfinite compound accepted")
		check(FileAccess.get_file_as_bytes(path) == before, "rejected save changed primary")
	var distinct_saved := AUTOSAVE.save_run({"sample": {1.0: "first", 2.0: "second"}}, path)
	check(distinct_saved, "distinct keys rejected")
	var backup_file := FileAccess.open(path + ".bak", FileAccess.WRITE)
	backup_file.store_string("synthetic backup")
	backup_file.close()
	var old_backup := FileAccess.get_file_as_bytes(path + ".bak")
	var collision := {60.215091705322266: "first", 60.21509: "second"}
	check(collision.size() == 2, "fixture keys collapsed before save")
	var old_primary := FileAccess.get_file_as_bytes(path)
	var collision_saved := AUTOSAVE.save_run({"sample": [{"nested": collision}]}, path)
	check(not collision_saved, "colliding dictionary accepted")
	check(FileAccess.get_file_as_bytes(path) == old_primary, "collision changed primary")
	check(FileAccess.get_file_as_bytes(path + ".bak") == old_backup, "collision changed backup")
	var inner := {60.215091705322266: "first", 60.21509: "second"}
	var outer := {}
	outer[inner] = "payload"
	var key_saved := AUTOSAVE.save_run({"sample": outer}, path)
	check(not key_saved, "collision within dictionary key accepted")
	check(FileAccess.get_file_as_bytes(path) == old_primary, "nested key changed primary")
	check(FileAccess.get_file_as_bytes(path + ".bak") == old_backup, "nested key changed backup")
	var array_key := {}
	array_key[[inner]] = "payload"
	check(not AUTOSAVE.save_run({"sample": array_key}, path), "collision within array key accepted")
	var alternating := {}
	alternating[{"branch": [{"child": inner}]}] = "payload"
	check(not AUTOSAVE.save_run({"sample": alternating}, path), "alternating key/value collision accepted")
	var positive := {}
	positive[{"branch": [{"child": {1.0: "first", 2.0: "second"}}]}] = "payload"
	check(AUTOSAVE.save_run({"sample": positive}, path), "noncolliding nested key rejected")
	var cleaned := AUTOSAVE.clear_run(path)
	check(cleaned, "cleanup failed")
	for error in errors:
		push_error(error)
	quit(0 if errors.is_empty() else 1)
