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
	check(ATOMIC._roundtrip_equal(snapshot, loaded.get("run_sandbox_snapshot", {})), "snapshot mismatch")
	check(not ATOMIC._roundtrip_equal(value, 1.41), "material change accepted")
	check(not ATOMIC._roundtrip_equal(snapshot, {}), "missing data accepted")
	check(not ATOMIC._roundtrip_equal(1.0, 1), "type change accepted")
	check(not ATOMIC._roundtrip_equal([value], [1.5]), "nested change accepted")
	check(not ATOMIC._roundtrip_equal(INF, INF), "infinity accepted")
	check(not ATOMIC._roundtrip_equal(NAN, NAN), "NaN accepted")
	var cleaned := AUTOSAVE.clear_run(path)
	check(cleaned, "cleanup failed")
	for error in errors:
		push_error(error)
	quit(0 if errors.is_empty() else 1)
