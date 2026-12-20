extends SceneTree

const ATOMIC := preload("res://scripts/atomic_config_file.gd")
const AUTOSAVE := preload("res://scripts/run_autosave.gd")

func _initialize() -> void:
	var value := snappedf(1.4, 0.1)
	var path := "user://atomic_float_roundtrip_test.cfg"
	var snapshot := {"sandbox_player_attack_speed_multiplier": value}
	assert(AUTOSAVE.save_run({"run_sandbox_snapshot": snapshot}, path))
	var loaded: Dictionary = AUTOSAVE.load_run(path)
	assert(ATOMIC._roundtrip_equal(snapshot, loaded.get("run_sandbox_snapshot", {})))
	assert(not ATOMIC._roundtrip_equal(snapshot, {"sandbox_player_attack_speed_multiplier": 1.41}))
	assert(not ATOMIC._roundtrip_equal(snapshot, {}))
	assert(not ATOMIC._roundtrip_equal(1.0, 1))
	assert(not ATOMIC._roundtrip_equal([value], [1.5]))
	assert(AUTOSAVE.clear_run(path))
	quit()
