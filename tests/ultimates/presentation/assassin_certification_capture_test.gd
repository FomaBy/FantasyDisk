extends SceneTree

## FAN-3942 focused gate for the Assassin live certification capture package.
##
## The renderer produces the evidence; this suite decides whether the evidence
## is complete and whether it actually reads. It checks the declared coverage
## against the canonical class profile, the measured per-beat readability
## against the caps the class manifest already declares, and the committed
## sheets as real PNG bytes — signature, IHDR geometry, decode and content hash.
## Every validator is shown to go red on a mutated copy, so a missing mode, a
## missing weapon, a missing viewport, a missing file, an unsmudged LFS pointer
## or a wrong dimension cannot pass as evidence.
##
##     python3 tools/godot_gate.py --headless --path . \
##       --script res://tests/ultimates/presentation/assassin_certification_capture_test.gd

const VisualContract := preload("res://tests/ultimates/presentation/visual_direction_contract_test.gd")
const Capture := preload("res://tests/ultimates/presentation/assassin_certification_live_capture.gd")
const Beats := preload("res://scripts/ultimates/presentation/contact_sheet_beats_contract.gd")
const Accessibility := preload("res://scripts/settings/ultimate_accessibility_settings.gd")
const Registry := preload("res://scripts/ultimates/registry/weapon_ultimate_registry.gd")
const WidgetScene := preload("res://scenes/ui/ultimate_hud/ultimate_hud_widget.tscn")
const PD := preload("res://scripts/progression_data.gd")

const CLASS_ID := "assassin"
const PROFILE_PATH := "res://data/ultimates/schema/v1/classes/assassin.json"
const CLASS_MANIFEST_PATH := "res://docs/design/references/weapon_ultimates/assassin/manifest.json"
const CAPTURE_MANIFEST_PATH := "res://docs/design/references/weapon_ultimates/assassin/certification_capture_manifest.json"
const POINTER_FIXTURE_PATH := "user://fan3942_assassin_capture_pointer.png"

## Readability floors. They sit well below every measured value in the committed
## package, so they fail on a real regression rather than on capture noise.
const MIN_HAZARDS_IN_FRAME := 4
const MIN_PLAYER_CONTRAST := 0.25
const MIN_HUD_BAND_CONTRAST := 0.35
const MIN_HUD_BANDS := 3
## The class declares `full_screen_flash_hz: 0.0` and
## `max_flash_coverage_ratio: 0.0`: no repeating full-screen flash at all. A
## frame whose near-white pixels pass this share is a full-screen flash.
const MAX_FLASH_PIXEL_RATIO := 0.05
const MIN_EFFECT_NODES_DRAWN := 1
const MIN_REDUCED_CHAKRAMS_COMPASS_RATIO := 0.04

const PNG_SIGNATURE := [137, 80, 78, 71, 13, 10, 26, 10]
const LFS_POINTER_PREFIX := "version https://git-lfs.github.com/spec/v1"
const SHA1_LENGTH := 40
const SHA256_LENGTH := 64
const ACCEPTED_CEILINGS := {
	"chakrams": {"nodes": 14, "coverage": 0.30},
	"shadow_daggers": {"nodes": 9, "coverage": 0.14},
	"venom_wire": {"nodes": 11, "coverage": 0.24},
}


func _initialize() -> void:
	var errors: Array[String] = []
	var profile := _load_json(PROFILE_PATH, errors)
	var class_manifest := _load_json(CLASS_MANIFEST_PATH, errors)
	var manifest := _load_json(CAPTURE_MANIFEST_PATH, errors)
	if not errors.is_empty():
		_finish(errors)
		return

	errors.append_array(declaration_violations(manifest, profile))
	errors.append_array(attestation_violations(manifest))
	errors.append_array(coverage_violations(manifest, class_manifest))
	errors.append_array(readability_violations(manifest, class_manifest))
	errors.append_array(contract_ceiling_violations(class_manifest))
	errors.append_array(_sheet_violations(manifest))
	_check_class_manifest_registration(class_manifest, manifest, errors)
	await _check_accessibility_modes(class_manifest, errors)
	_check_negative_probes(manifest, profile, class_manifest, errors)
	_finish(errors)


func contract_ceiling_violations(class_manifest: Dictionary) -> Array[String]:
	var violations: Array[String] = []
	for weapon_id in ACCEPTED_CEILINGS:
		var weapon := _weapons_by_id(class_manifest).get(weapon_id, {}) as Dictionary
		var accepted := ACCEPTED_CEILINGS[weapon_id] as Dictionary
		if int((weapon.get("performance", {}) as Dictionary).get("max_visual_nodes", 999)) > int(accepted["nodes"]):
			violations.append("%s visual-node ceiling was relaxed" % weapon_id)
		if float((weapon.get("quality", {}) as Dictionary).get("max_viewport_coverage_ratio", 1.0)) > float(accepted["coverage"]):
			violations.append("%s coverage ceiling was relaxed" % weapon_id)
	return violations


## The package must describe the canonical class, not a convenient subset of it.
func declaration_violations(manifest: Dictionary, profile: Dictionary) -> Array[String]:
	var violations: Array[String] = []
	if str(manifest.get("class_id", "")) != CLASS_ID:
		violations.append("capture manifest must be class-local to %s" % CLASS_ID)
	if str(manifest.get("issue", "")) != "FAN-3942":
		violations.append("capture manifest must record its issue")
	var canonical := _string_array(manifest.get("canonical_weapon_ids", []))
	var expected := _profile_weapon_ids(profile)
	if canonical != expected:
		violations.append("canonical weapon ids %s do not match the class profile %s" % [str(canonical), str(expected)])
	if canonical != _string_array(Capture.WEAPON_IDS):
		violations.append("canonical weapon ids do not match the capture script")
	var mode_ids: Array[String] = []
	for raw_mode in manifest.get("presentation_modes", []) as Array:
		mode_ids.append(str((raw_mode as Dictionary).get("id", "")))
	if mode_ids != _capture_mode_ids():
		violations.append("presentation modes %s do not match the four required modes %s" % [str(mode_ids), str(_capture_mode_ids())])
	if _string_array(manifest.get("beats", [])) != _string_array(Capture.BEAT_IDS):
		violations.append("declared beats must be release, active and recovery")
	var viewports := _viewports_by_id(manifest)
	if viewports.size() != Capture.VIEWPORTS.size():
		violations.append("expected %d declared viewports, found %d" % [Capture.VIEWPORTS.size(), viewports.size()])
	for raw_viewport in Capture.VIEWPORTS:
		var required := raw_viewport as Dictionary
		var id := str(required["id"])
		var size := required["size"] as Vector2i
		var declared := viewports.get(id, {}) as Dictionary
		if declared.is_empty():
			violations.append("viewport %s is not declared" % id)
			continue
		if int(declared.get("width", 0)) != size.x or int(declared.get("height", 0)) != size.y:
			violations.append("viewport %s declares %dx%d, expected %dx%d" % [
				id, int(declared.get("width", 0)), int(declared.get("height", 0)), size.x, size.y,
			])
	violations.append_array(_source_violations(manifest))
	violations.append_array(_capture_block_violations(manifest))
	return violations


## The capture must name a source that already exists. A manifest that pointed at
## the commit carrying it could never be verified.
func _source_violations(manifest: Dictionary) -> Array[String]:
	var violations: Array[String] = []
	var source := manifest.get("source", {}) as Dictionary
	if str(source.get("ref", "")).is_empty():
		violations.append("source.ref must name the captured checkout")
	var commit_sha := str(source.get("commit_sha", ""))
	var tree_sha := str(source.get("tree_sha", ""))
	var base_sha := str(source.get("base_sha", ""))
	for field in ["commit_sha", "tree_sha", "base_sha"]:
		var value := str(source.get(field, ""))
		if not _is_hex(value, SHA1_LENGTH):
			violations.append("source.%s must be a lowercase 40-hex object id, found %s" % [field, value])
	if _is_hex(commit_sha, SHA1_LENGTH) and _is_hex(tree_sha, SHA1_LENGTH):
		var output: Array = []
		if OS.execute("git", ["cat-file", "-e", "%s^{commit}" % commit_sha], output, true) != 0:
			violations.append("source.commit_sha must resolve to a Git commit in this checkout")
		else:
			output.clear()
			if OS.execute("git", ["merge-base", "--is-ancestor", base_sha, commit_sha], output, true) != 0:
				violations.append("source.base_sha must be an ancestor of source.commit_sha")
			output.clear()
			var status := OS.execute("git", ["rev-parse", "%s^{tree}" % commit_sha], output, true)
			var resolved_tree := "".join(output).strip_edges().to_lower()
			if status != 0 or resolved_tree != tree_sha:
				violations.append("source.tree_sha must be the tree owned by source.commit_sha")
			output.clear()
			if OS.execute("git", ["merge-base", "--is-ancestor", commit_sha, "HEAD"], output, true) != 0:
				violations.append("source.commit_sha must be an ancestor of the candidate under test")
			else:
				output.clear()
				if OS.execute("git", ["diff", "--name-only", "%s..HEAD" % commit_sha], output, true) != 0:
					violations.append("source applicability diff could not be resolved")
				else:
					for path in "\n".join(output).split("\n", false):
						if not _is_evidence_only_path(path, commit_sha):
							violations.append("source is stale: post-capture runtime/tooling change %s" % path)
	return violations


func _is_evidence_only_path(path: String, source_sha: String) -> bool:
	if VisualContract.is_capture_inert_ci_change(path, source_sha):
		return true
	if path in [
		"scripts/ultimates/presentation/ultimate_visual_direction_contract.gd",
		"tests/ultimates/presentation/assassin_certification_capture_test.gd",
		"tests/ultimates/presentation/beat_routing_gate_test.gd",
		"tests/ultimates/presentation/doctor_certification_capture_test.gd",
		"tests/ultimates/presentation/druid_certification_capture_test.gd",
		"tests/ultimates/presentation/visual_direction_contract_test.gd",
	]:
		return true
	if path == "CHANGELOG.md" or path == "assets/marketing/fantasydisk_031_announcement.png" \
		or path == "assets/marketing/fantasydisk_031_announcement.png.import" \
		or path.begins_with("docs/design/references/release_0_3_1/") \
		or path == "assets/marketing/fantasydisk_032_announcement.png" \
		or path == "assets/marketing/fantasydisk_032_announcement.png.import" \
		or path.begins_with("docs/design/references/release_0_3_2/"):
		return true
	if path.begins_with("evidence/FAN-3966/") or path.begins_with("evidence/FAN-3967/"):
		return true
	if path in [
		"skills/codex/fantasydisk-release-director/SKILL.md",
		"skills/codex/fantasydisk-release-director/scripts/github_release_publish.py",
		"tests/test_update_release_pipeline.py",
		"tests/ultimates/presentation/guitarist_certification_live_capture.gd",
	]:
		return true
	for other_class in ["druid", "elementalist", "guitarist", "knight"]:
		if other_class == CLASS_ID:
			continue
		if path.begins_with("scenes/vfx/ultimates/%s/" % other_class) \
			or path.begins_with("docs/design/references/weapon_ultimates/%s/" % other_class) \
			or path.begins_with("docs/design/reference-assets-lfs/ultimate-certification/%s/" % other_class):
			return true
	if path == "data/ultimates/text/ru.json":
		return _is_capture_inert_ru_text(source_sha, FileAccess.get_file_as_string("res://%s" % path))
	if path in ["project.godot", "export_presets.cfg", "scripts/patch_notes_data.gd"]:
		var original := _source_file_text(source_sha, path)
		if original.is_empty() or not FileAccess.file_exists("res://%s" % path):
			return false
		return _is_release_only_content(path, original, FileAccess.get_file_as_string("res://%s" % path))
	for class_id in ["assassin", "doctor", "druid"]:
		var reference_root := "docs/design/references/weapon_ultimates/%s/" % class_id
		if path in [
			"%smanifest.json" % reference_root,
			"%scertification_capture_manifest.json" % reference_root,
			"%scertification_readability_report.md" % reference_root,
		] or path.begins_with(
			"docs/design/reference-assets-lfs/ultimate-certification/%s/" % class_id
		):
			return true
	return false


func _source_file_text(source_sha: String, path: String) -> String:
	var output: Array = []
	if OS.execute("git", ["show", "%s:%s" % [source_sha, path]], output, true) != 0:
		return ""
	return "".join(output)


## Russian descriptions only feed the hidden Codex panel/native hover tooltip
## during these combat captures. The visible HUD title and the full table shape
## remain pinned; any other localized edit still stales the captured source.
func _is_capture_inert_ru_text(source_sha: String, current_text: String) -> bool:
	var original_text := _source_file_text(source_sha, "data/ultimates/text/ru.json")
	if original_text.is_empty():
		return false
	var before_value = JSON.parse_string(original_text)
	var after_value = JSON.parse_string(current_text)
	if not before_value is Dictionary or not after_value is Dictionary:
		return false
	var before := before_value as Dictionary
	var after := after_value as Dictionary
	if before.keys() != after.keys() or before.get("schema_version") != 1 or after.get("schema_version") != 1 \
		or before.get("locale") != "ru" or after.get("locale") != "ru":
		return false
	var before_profiles = before.get("profiles")
	var after_profiles = after.get("profiles")
	if not before_profiles is Dictionary or not after_profiles is Dictionary:
		return false
	if (before_profiles as Dictionary).keys() != (after_profiles as Dictionary).keys():
		return false
	var normalized := before.duplicate(true)
	var changed := false
	for key in (before_profiles as Dictionary).keys():
		var old_value = (before_profiles as Dictionary)[key]
		var new_value = (after_profiles as Dictionary)[key]
		if not old_value is Dictionary or not new_value is Dictionary:
			return false
		var old_entry := old_value as Dictionary
		var new_entry := new_value as Dictionary
		if old_entry.keys() != new_entry.keys() or old_entry.size() != 2 \
			or not old_entry.has("title") or not old_entry.has("description") \
			or old_entry.get("title") != new_entry.get("title") \
			or not old_entry.get("description") is String or not new_entry.get("description") is String \
			or str(old_entry["description"]).strip_edges().is_empty() \
			or str(new_entry["description"]).strip_edges().is_empty():
			return false
		if old_entry["description"] != new_entry["description"]:
			changed = true
		((normalized["profiles"] as Dictionary)[key] as Dictionary)["description"] = new_entry["description"]
	return changed and normalized == after


## Exercise every changed description for this class in the same HUD widget
## used by the live capture. The adapter mounts it mouse-ignoring, and its
## custom Codex panel stays hidden; therefore these edits cannot paint pixels.
func _check_ru_text_visibility(old_text: String, new_text: String, errors: Array[String]) -> void:
	var adapter_text := FileAccess.get_file_as_string("res://scripts/ui/ultimate_hud/ultimate_hud_runtime_adapter.gd")
	_expect(adapter_text.contains("_widget.mouse_filter = Control.MOUSE_FILTER_IGNORE"),
		"the capture HUD must ignore mouse hover tooltips", errors)
	var old_profiles := (JSON.parse_string(old_text) as Dictionary).get("profiles", {}) as Dictionary
	var new_profiles := (JSON.parse_string(new_text) as Dictionary).get("profiles", {}) as Dictionary
	for key in old_profiles.keys():
		if not str(key).begins_with("%s/" % CLASS_ID):
			continue
		var old_entry := old_profiles[key] as Dictionary
		var new_entry := new_profiles.get(key, {}) as Dictionary
		if str(old_entry.get("description", "")) == str(new_entry.get("description", "")):
			continue
		var widget := WidgetScene.instantiate() as Control
		root.add_child(widget)
		widget.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var state := {
			"selection": {
				"class_id": CLASS_ID,
				"weapon_id": str(key).get_slice("/", 1),
				"profile_id": str(key),
				"weapon_title": "Capture weapon",
			},
			"ultimate": {"title": str(old_entry["title"]), "description": str(old_entry["description"])},
			"input": {"device": "keyboard"},
		}
		widget.call("apply_state", state)
		var before_labels := _visible_hud_labels(widget)
		var before_size := widget.get_combined_minimum_size()
		var tooltip := widget.call("codex_tooltip") as Control
		_expect(tooltip != null and not tooltip.visible,
			"%s old description must stay in the hidden Codex panel" % key, errors)
		(state["ultimate"] as Dictionary)["description"] = str(new_entry["description"])
		widget.call("apply_state", state)
		_expect(_visible_hud_labels(widget) == before_labels and widget.get_combined_minimum_size() == before_size,
			"%s description edit must leave visible HUD labels and size unchanged" % key, errors)
		_expect(tooltip != null and not tooltip.visible,
			"%s new description must stay in the hidden Codex panel" % key, errors)
		widget.free()


func _visible_hud_labels(node: Node) -> Array[String]:
	var labels: Array[String] = []
	for child in node.get_children():
		var canvas := child as CanvasItem
		if canvas != null and not canvas.visible:
			continue
		if child is Label:
			labels.append((child as Label).text)
		labels.append_array(_visible_hud_labels(child))
	return labels


## Ignore only version assignment values; every other project/export setting
## must still match the captured source byte for byte.
func _is_release_only_content(path: String, original: String, current: String) -> bool:
	if path == "scripts/patch_notes_data.gd":
		return _has_only_new_patch_notes(original, current)
	var normalized_original := _without_release_versions(path, original)
	return not normalized_original.is_empty() and normalized_original == _without_release_versions(path, current)


func _without_release_versions(path: String, contents: String) -> String:
	var rules := {
		"project.godot": {"application": ["config/version"]},
		"export_presets.cfg": {
			"preset.0.options": ["application/short_version", "application/version"],
			"preset.1.options": ["application/file_version", "application/product_version"],
		},
	}
	if not rules.has(path):
		return ""
	var sections := rules[path] as Dictionary
	var lines := contents.split("\n", true)
	var section := ""
	var seen := {}
	for index in range(lines.size()):
		var line := lines[index]
		if line.begins_with("[") and line.ends_with("]"):
			section = line.substr(1, line.length() - 2)
			continue
		var keys: Array = sections.get(section, [])
		for key in keys:
			var assignment := "%s=" % key
			if not line.begins_with(assignment):
				continue
			var quoted := "%s\"" % assignment
			if not line.begins_with(quoted) or not line.ends_with("\""):
				return ""
			var value := line.substr(quoted.length(), line.length() - quoted.length() - 1)
			if not _is_dotted_version(value):
				return ""
			var slot := "%s/%s" % [section, key]
			if seen.has(slot):
				return ""
			seen[slot] = true
			lines[index] = "%s\"<release-version>\"" % assignment
	for required_section in sections:
		for key in sections[required_section] as Array:
			if not seen.has("%s/%s" % [required_section, key]):
				return ""
	return "\n".join(lines)


func _is_dotted_version(value: String) -> bool:
	var pattern := RegEx.new()
	return pattern.compile("^[0-9]+(\\.[0-9]+){2,3}$") == OK and pattern.search(value) != null


## The patch notes file may gain one leading text-only release entry. The
## captured definitions and functions below it must remain byte-identical.
func _has_only_new_patch_notes(original: String, current: String) -> bool:
	const MARKER := "const PATCH_NOTES := [\n"
	var marker_at := original.find(MARKER)
	if marker_at < 0 or current.find(MARKER) != marker_at:
		return false
	var split_at := marker_at + MARKER.length()
	if not current.begins_with(original.substr(0, split_at)) or not current.ends_with(original.substr(split_at)):
		return false
	var added_length := current.length() - original.length()
	if added_length <= 0:
		return false
	var lines := current.substr(split_at, added_length).split("\n", false)
	if lines.size() < 7 or lines[0] != "\t{" or lines[3] != "\t\t\"highlights\": [" \
		or lines[lines.size() - 2] != "\t\t]," or lines[lines.size() - 1] != "\t},":
		return false
	if not _is_dotted_version(_release_entry_value(lines[1], "version")):
		return false
	var date := _release_entry_value(lines[2], "date")
	var date_pattern := RegEx.new()
	if date_pattern.compile("^[0-9]{4}-[0-9]{2}-[0-9]{2}$") != OK or date_pattern.search(date) == null:
		return false
	for index in range(4, lines.size() - 2):
		var line := lines[index]
		if not line.begins_with("\t\t\t\"") or not line.ends_with("\",") or line.length() <= 6:
			return false
		var highlight := line.substr(4, line.length() - 6)
		if highlight.contains("\"") or highlight.contains("\\"):
			return false
	return true


func _release_entry_value(line: String, key: String) -> String:
	var prefix := "\t\t\"%s\": \"" % key
	if not line.begins_with(prefix) or not line.ends_with("\","):
		return ""
	var value := line.substr(prefix.length(), line.length() - prefix.length() - 2)
	return "" if value.contains("\"") or value.contains("\\") else value


func _capture_block_violations(manifest: Dictionary) -> Array[String]:
	var violations: Array[String] = []
	var capture := manifest.get("capture", {}) as Dictionary
	for field in [
		"method", "capture_script", "focused_test", "godot_version", "renderer",
		"video_adapter", "platform", "beat_source", "captured_at",
	]:
		if str(capture.get(field, "")).is_empty():
			violations.append("capture.%s must be recorded" % field)
	if int(capture.get("seed", 0)) == 0:
		violations.append("capture.seed must record the pinned generator seed")
	if int(capture.get("fixed_fps", 0)) <= 0:
		violations.append("capture.fixed_fps must record the deterministic step")
	if not bool(capture.get("real_activation", false)) or str(capture.get("activation_entry", "")) != "Player.activate_ultimate":
		violations.append("capture must prove the shipped Player activation entry point")
	if not FileAccess.file_exists("res://%s" % str(capture.get("capture_script", ""))):
		violations.append("capture.capture_script must exist: %s" % str(capture.get("capture_script", "")))
	var commands := manifest.get("commands", {}) as Dictionary
	for field in ["live_capture", "focused_test", "static_guard", "lfs_integrity"]:
		if str(commands.get(field, "")).is_empty():
			violations.append("commands.%s must be recorded" % field)
		elif str(commands.get(field, "")).contains("<"):
			violations.append("commands.%s contains an unresolved placeholder" % field)
	var expected_static_guard := "python3 tools/quality_static_guard.py --changed-ref %s" % str((manifest.get("source", {}) as Dictionary).get("base_sha", ""))
	if str(commands.get("static_guard", "")) != expected_static_guard:
		violations.append("commands.static_guard must run against the recorded source base")
	return violations


func attestation_violations(manifest: Dictionary) -> Array[String]:
	var violations: Array[String] = []
	var signed := manifest.duplicate(true)
	var declared := str(signed.get("attestation_sha256", ""))
	signed.erase("attestation_sha256")
	if not _is_hex(declared, SHA256_LENGTH) or JSON.stringify(signed).sha256_text() != declared:
		violations.append("capture attestation does not match the immutable payload")
	for raw_sample in manifest.get("samples", []) as Array:
		var sample := (raw_sample as Dictionary).duplicate(true)
		var digest := str(sample.get("record_sha256", ""))
		sample.erase("record_sha256")
		if not _is_hex(digest, SHA256_LENGTH) or JSON.stringify(sample).sha256_text() != digest:
			violations.append("sample record attestation mismatch")
			break
	return violations


## Every weapon, in every mode, at every viewport, at every beat — or nothing.
func coverage_violations(manifest: Dictionary, class_manifest: Dictionary) -> Array[String]:
	var violations: Array[String] = []
	var scenes := _scene_paths(class_manifest)
	var weapons := _weapons_by_id(class_manifest)
	var viewports := _viewports_by_id(manifest)
	var seen := {}
	for raw_sample in manifest.get("samples", []) as Array:
		var sample := raw_sample as Dictionary
		var key := "%s/%s/%s/%s" % [
			str(sample.get("weapon_id", "")), str(sample.get("mode", "")),
			str(sample.get("viewport", "")), str(sample.get("beat", "")),
		]
		if seen.has(key):
			violations.append("duplicate sample %s" % key)
		seen[key] = sample
		var declared := viewports.get(str(sample.get("viewport", "")), {}) as Dictionary
		if int(sample.get("width", 0)) != int(declared.get("width", -1)) \
				or int(sample.get("height", 0)) != int(declared.get("height", -1)):
			violations.append("sample %s was measured at %dx%d, not at its declared viewport" % [
				key, int(sample.get("width", 0)), int(sample.get("height", 0)),
			])
		var expected_scene := str(scenes.get(str(sample.get("weapon_id", "")), ""))
		if str(sample.get("presentation_scene", "")) != expected_scene:
			violations.append("sample %s names scene %s, expected the shipped %s" % [
				key, str(sample.get("presentation_scene", "")), expected_scene,
			])
		if not bool(sample.get("activation_started", false)):
			violations.append("sample %s did not start through Player activation" % key)
		var mode := _capture_mode(str(sample.get("mode", "")))
		var accessibility := sample.get("accessibility", {}) as Dictionary
		var state := sample.get("presentation_state", {}) as Dictionary
		if bool(accessibility.get(Accessibility.REDUCED_MOTION_KEY, false)) != bool(mode.get("reduced_motion", false)) \
				or bool(accessibility.get(Accessibility.PHOTOSENSITIVITY_SAFE_KEY, false)) != bool(mode.get("photosensitivity_safe", false)):
			violations.append("sample %s accessibility provenance does not match its mode" % key)
		if bool(state.get("reduced_motion", false)) != bool(mode.get("reduced_motion", false)) \
				or bool(state.get("photosensitivity_safe", false)) != bool(mode.get("photosensitivity_safe", false)):
			violations.append("sample %s live scene did not consume its mode" % key)
		if not bool(state.get("cast_pose_bound", false)):
			violations.append("sample %s did not realize the declared cast pose" % key)
		if not str(state.get("cast_pose_binding_error", "missing_diagnostic")).is_empty():
			violations.append("sample %s cast-pose binding reported %s" % [key, str(state.get("cast_pose_binding_error"))])
		var presence := ((weapons.get(str(sample.get("weapon_id", "")), {}) as Dictionary).get("presence", {}) as Dictionary)
		var declared_dip := float(presence.get("time_scale_dip", 0.0))
		if not is_equal_approx(float(state.get("time_scale_dip", -1.0)), declared_dip):
			violations.append("sample %s time-scale declaration does not match the live scene" % key)
		if str(sample.get("beat", "")) in ["active", "recovery"]:
			var observed_minimum := float(state.get("minimum_time_scale_observed", 1.0))
			if bool(mode.get("reduced_motion", false)) and observed_minimum < 0.99:
				violations.append("sample %s reduced motion did not suppress the global time-scale dip" % key)
			elif not bool(mode.get("reduced_motion", false)) and declared_dip > 0.0 and observed_minimum > declared_dip + 0.001:
				violations.append("sample %s did not realize the declared time-scale dip" % key)
			elif declared_dip <= 0.0 and observed_minimum < 0.99:
				violations.append("sample %s realized an undeclared global time-scale dip" % key)
	for weapon_id in _string_array(manifest.get("canonical_weapon_ids", [])):
		for mode_id in _capture_mode_ids():
			for raw_viewport in Capture.VIEWPORTS:
				for beat_id in _string_array(manifest.get("beats", [])):
					var key := "%s/%s/%s/%s" % [weapon_id, mode_id, str((raw_viewport as Dictionary)["id"]), beat_id]
					if not seen.has(key):
						violations.append("missing live evidence for %s" % key)
	return violations


## Measured readability, judged against what the class already declares.
func readability_violations(manifest: Dictionary, class_manifest: Dictionary) -> Array[String]:
	var violations: Array[String] = []
	var weapons := _weapons_by_id(class_manifest)
	var declared_beats := Beats.frames_for_class(CLASS_ID)
	for raw_sample in manifest.get("samples", []) as Array:
		var sample := raw_sample as Dictionary
		var weapon_id := str(sample.get("weapon_id", ""))
		var mode_id := str(sample.get("mode", ""))
		var key := "%s/%s/%s/%s" % [weapon_id, mode_id, str(sample.get("viewport", "")), str(sample.get("beat", ""))]
		var weapon := weapons.get(weapon_id, {}) as Dictionary
		if weapon.is_empty():
			violations.append("sample %s names a weapon the class manifest does not carry" % key)
			continue
		var quality := weapon.get("quality", {}) as Dictionary
		var presence := weapon.get("presence", {}) as Dictionary
		if not bool(sample.get("required_nodes_present", false)):
			violations.append("%s: the beat's required presentation nodes were not drawn" % key)
		if int(sample.get("effect_nodes_drawn", 0)) < MIN_EFFECT_NODES_DRAWN:
			violations.append("%s: the live presentation drew nothing" % key)
		var coverage := float(sample.get("effect_box_ratio", 1.0))
		var cap := float(quality.get("max_viewport_coverage_ratio", 0.0))
		if cap <= 0.0:
			violations.append("%s: the class manifest declares no coverage cap" % key)
		elif coverage > cap:
			violations.append("%s: measured coverage %.4f is over the declared cap %.2f" % [key, coverage, cap])
		if str(sample.get("weapon_id", "")) == "chakrams" \
				and mode_id == "reduced_motion" \
				and str(sample.get("beat", "")) in ["active", "recovery"] \
				and coverage < MIN_REDUCED_CHAKRAMS_COMPASS_RATIO:
			violations.append("%s: reduced-motion compass coverage %.4f is below the readable %.2f floor" % [key, coverage, MIN_REDUCED_CHAKRAMS_COMPASS_RATIO])
		if bool(presence.get("fullscreen_footprint", false)) and float(sample.get("backdrop_box_ratio", 0.0)) < 1.0:
			violations.append("%s: the declared full-screen backdrop did not reach the viewport" % key)
		if not bool(sample.get("hud_bands_clear", false)):
			violations.append("%s: the presentation box overlapped a live HUD band" % key)
		if int(sample.get("hud_bands_measured", 0)) < MIN_HUD_BANDS:
			violations.append("%s: only %d live HUD bands were in frame" % [key, int(sample.get("hud_bands_measured", 0))])
		if float(sample.get("hud_band_min_contrast", 0.0)) < MIN_HUD_BAND_CONTRAST:
			violations.append("%s: HUD band contrast fell to %.3f" % [key, float(sample.get("hud_band_min_contrast", 0.0))])
		if float(sample.get("player_contrast", 0.0)) < MIN_PLAYER_CONTRAST:
			violations.append("%s: the player read fell to %.3f" % [key, float(sample.get("player_contrast", 0.0))])
		if float(sample.get("flash_pixel_ratio", 1.0)) > MAX_FLASH_PIXEL_RATIO:
			violations.append("%s: %.4f of the frame is near-white, which is a full-screen flash" % [
				key, float(sample.get("flash_pixel_ratio", 1.0)),
			])
		var hazards := int(sample.get("hazards_in_frame", 0))
		if mode_id == "crowded":
			var crowd_cap := int((weapon.get("performance", {}) as Dictionary).get("crowd_cap", 0))
			if hazards < crowd_cap:
				violations.append("%s: crowded mode held %d hazards, below the declared cap %d" % [key, hazards, crowd_cap])
		elif hazards < MIN_HAZARDS_IN_FRAME:
			violations.append("%s: only %d hazards stayed in frame" % [key, hazards])
		violations.append_array(_beat_time_violations(key, sample, weapon, declared_beats.get(weapon_id, [])))
	return violations


## Every sample must land on the exact frame-local beat declared by the shared
## contract. Release, active and recovery are all captured from the live scene.
func _beat_time_violations(key: String, sample: Dictionary, _weapon: Dictionary, declared: Variant) -> Array[String]:
	var violations: Array[String] = []
	var beat_id := str(sample.get("beat", ""))
	var declared_time := _declared_beat_time(declared, beat_id)
	if declared_time < 0.0:
		violations.append("%s: the shared beats contract declares no %s beat" % [key, beat_id])
		return violations
	if not is_equal_approx(float(sample.get("declared_beat_seconds", -1.0)), declared_time):
		violations.append("%s: declared beat time does not match the shared contract %.3f" % [key, declared_time])
	if not is_equal_approx(float(sample.get("beat_seconds", -1.0)), declared_time):
		violations.append("%s: sampled at %.3fs instead of its declared beat %.3fs" % [key, float(sample.get("beat_seconds", -1.0)), declared_time])
	var observed_time := float((sample.get("presentation_state", {}) as Dictionary).get("elapsed_seconds", -1.0))
	if not is_equal_approx(observed_time, declared_time):
		violations.append("%s: live scene clock was %.3fs at declared beat %.3fs" % [key, observed_time, declared_time])
	return violations


func _declared_beat_time(declared: Variant, beat_id: String) -> float:
	if not declared is Array:
		return -1.0
	for raw_beat in declared as Array:
		var beat := raw_beat as Dictionary
		if str(beat.get("phase", "")) == beat_id:
			return float(beat.get("time", -1.0))
	return -1.0


## The committed sheets, as bytes on disk.
func _sheet_violations(manifest: Dictionary) -> Array[String]:
	var violations: Array[String] = []
	var matrix_viewports := {}
	var sheets := manifest.get("sheets", []) as Array
	if sheets.size() != Capture.VIEWPORTS.size() * Capture.BEAT_IDS.size():
		violations.append("expected one committed sheet per viewport and beat, found %d" % sheets.size())
	for raw_sheet in sheets:
		var sheet := raw_sheet as Dictionary
		var path := "res://%s" % str(sheet.get("path", ""))
		var size := Vector2i(int(sheet.get("width", 0)), int(sheet.get("height", 0)))
		var viewport_id := str(sheet.get("viewport", ""))
		var beat_id := str(sheet.get("beat", ""))
		var required_size := _capture_viewport_size(viewport_id)
		if str(sheet.get("kind", "")) == "beat_mode_matrix" and Capture.BEAT_IDS.has(beat_id):
			matrix_viewports["%s/%s" % [viewport_id, beat_id]] = true
		else:
			violations.append("%s declares an unknown sheet kind" % path)
		if size != required_size:
			violations.append("%s declares %s for viewport %s, expected %s" % [path, size, viewport_id, required_size])
		if not _is_hex(str(sheet.get("sha256", "")), SHA256_LENGTH):
			violations.append("%s must record a lowercase sha256 content hash" % path)
		for violation in png_violations(path, size):
			violations.append("%s: %s" % [path, violation])
		if FileAccess.file_exists(path):
			var digest := FileAccess.get_sha256(path).to_lower()
			if digest != str(sheet.get("sha256", "")).to_lower():
				violations.append("%s: content hash %s does not match the declared %s" % [
					path, digest, str(sheet.get("sha256", "")),
				])
	for raw_viewport in Capture.VIEWPORTS:
		var id := str((raw_viewport as Dictionary)["id"])
		for beat_id in Capture.BEAT_IDS:
			if not matrix_viewports.has("%s/%s" % [id, beat_id]):
				violations.append("no mode-coverage sheet was committed for viewport %s beat %s" % [id, beat_id])
	return violations


func _capture_viewport_size(viewport_id: String) -> Vector2i:
	for raw_viewport in Capture.VIEWPORTS:
		var viewport := raw_viewport as Dictionary
		if str(viewport.get("id", "")) == viewport_id:
			return viewport.get("size", Vector2i.ZERO) as Vector2i
	return Vector2i.ZERO


## Real PNG bytes: an unsmudged LFS pointer, a truncated write and a wrong-sized
## sheet all look like a committed file until the header is read.
func png_violations(path: String, expected_size: Vector2i) -> Array[String]:
	var violations: Array[String] = []
	if not FileAccess.file_exists(path):
		violations.append("missing")
		return violations
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null or file.get_length() < 24:
		violations.append("truncated")
		return violations
	var head := file.get_buffer(PNG_SIGNATURE.size())
	if head != PackedByteArray(PNG_SIGNATURE):
		file.seek(0)
		var text := file.get_buffer(LFS_POINTER_PREFIX.length())
		file.close()
		violations.append("lfs_pointer" if text == LFS_POINTER_PREFIX.to_utf8_buffer() else "not_png")
		return violations
	file.big_endian = true
	var ihdr_length := file.get_32()
	var chunk_type := file.get_buffer(4).get_string_from_ascii()
	var width := file.get_32()
	var height := file.get_32()
	file.close()
	if ihdr_length != 13 or chunk_type != "IHDR":
		violations.append("missing_ihdr")
		return violations
	if width != expected_size.x or height != expected_size.y:
		violations.append("ihdr_size:%dx%d" % [width, height])
		return violations
	var image := Image.load_from_file(path)
	if image == null or image.is_empty():
		violations.append("decode_failed")
	elif image.get_size() != expected_size:
		violations.append("decoded_size:%s" % str(image.get_size()))
	return violations


## The CI selector hydrates evidence.contact_sheets. Keep the four current
## certification sheets plus the four retained authored timeline sheets there.
func _check_class_manifest_registration(class_manifest: Dictionary, manifest: Dictionary, errors: Array[String]) -> void:
	var evidence := class_manifest.get("evidence", {}) as Dictionary
	var hydrated := _string_array(evidence.get("contact_sheets", []))
	var authored := _string_array(evidence.get("authored_timeline_sheets", []))
	if authored.size() != Capture.VIEWPORTS.size():
		errors.append("the four authored timeline sheets must stay declared as authored_timeline_sheets")
	for path in authored:
		if path not in hydrated:
			errors.append("authored timeline sheet %s must be reachable through evidence.contact_sheets" % path)
		if not FileAccess.file_exists("res://%s" % path):
			errors.append("authored timeline sheet %s must still exist" % path)
	if hydrated.size() != Capture.VIEWPORTS.size() + authored.size():
		errors.append("evidence.contact_sheets must contain four certification and four authored sheets")
	var live := evidence.get("live_capture", {}) as Dictionary
	if live.is_empty():
		errors.append("the class manifest must declare evidence.live_capture")
		return
	if str(live.get("issue", "")) != "FAN-3942":
		errors.append("evidence.live_capture must record its issue")
	if _string_array(live.get("modes", [])) != _capture_mode_ids():
		errors.append("evidence.live_capture must declare all four presentation modes")
	if _string_array(live.get("weapon_ids", [])) != _string_array(manifest.get("canonical_weapon_ids", [])):
		errors.append("evidence.live_capture must declare the canonical weapon ids")
	var source := manifest.get("source", {}) as Dictionary
	for pair in [["source_commit_sha", "commit_sha"], ["source_tree_sha", "tree_sha"], ["source_ref", "ref"]]:
		if str(live.get(pair[0], "")) != str(source.get(pair[1], "")):
			errors.append("evidence.live_capture.%s must match the capture manifest" % pair[0])
	var viewports := live.get("viewports", {}) as Dictionary
	for raw_viewport in Capture.VIEWPORTS:
		var required := raw_viewport as Dictionary
		var size := required["size"] as Vector2i
		if str(viewports.get(str(required["id"]), "")) != "%dx%d" % [size.x, size.y]:
			errors.append("evidence.live_capture.viewports must declare %s as %dx%d" % [str(required["id"]), size.x, size.y])
	for field in ["capture_manifest", "readability_report", "capture_script", "focused_test"]:
		var path := str(live.get(field, ""))
		if path.is_empty() or not FileAccess.file_exists("res://%s" % path):
			errors.append("evidence.live_capture.%s must name an existing file, found %s" % [field, path])
	if str(live.get("capture_manifest", "")) != CAPTURE_MANIFEST_PATH.trim_prefix("res://"):
		errors.append("evidence.live_capture.capture_manifest must point at this package")


func _check_accessibility_modes(class_manifest: Dictionary, errors: Array[String]) -> void:
	var registry = Registry.new(PD.WEAPONS_BY_CLASS)
	var modes := [
		{"reduced": false, "photo": false},
		{"reduced": true, "photo": false},
		{"reduced": false, "photo": true},
		{"reduced": true, "photo": true},
	]
	for mode in modes:
		Accessibility.apply_snapshot(root, {
			Accessibility.REDUCED_MOTION_KEY: bool(mode["reduced"]),
			Accessibility.PHOTOSENSITIVITY_SAFE_KEY: bool(mode["photo"]),
		})
		root.set_meta("screen_shake", true)
		for raw_weapon in class_manifest.get("weapons", []) as Array:
			var weapon := raw_weapon as Dictionary
			var scene := (load("res://%s" % str(weapon.get("scene_path", ""))) as PackedScene).instantiate() as Node2D
			root.add_child(scene)
			await process_frame
			if scene.has_method("begin"):
				scene.call("begin", registry, {}, 0)
			var state := scene.call("presence_snapshot") as Dictionary if scene.has_method("presence_snapshot") else {}
			var key := "%s/%s" % [CLASS_ID, str(weapon.get("weapon_id", ""))]
			_expect(bool(state.get("reduced_motion", false)) == bool(mode["reduced"]), "%s must apply the reduced-motion root flag" % key, errors)
			_expect(bool(state.get("photosensitivity_safe", false)) == bool(mode["photo"]), "%s must apply the photosensitivity-safe root flag" % key, errors)
			if bool(mode["reduced"]):
				_expect(int(state.get("motion_tracks_disabled", 0)) > 0, "%s reduced motion must replace a fast motion channel" % key, errors)
			if bool(mode["photo"]):
				_expect(int(state.get("photosensitive_nodes", 0)) > 0, "%s photosensitivity-safe must replace a bright authored surface" % key, errors)
			var backdrop := scene.get_node_or_null("BackdropLayer/BackdropVeil") as Control
			var screen_space: bool = backdrop != null and backdrop.get_parent() is CanvasLayer \
				and backdrop.get_meta("fullscreen_layer", false) == true \
				and backdrop.anchor_left == 0.0 and backdrop.anchor_top == 0.0 \
				and backdrop.anchor_right == 1.0 and backdrop.anchor_bottom == 1.0
			if str(weapon.get("weapon_id", "")) == "chakrams":
				screen_space = screen_space and backdrop is ColorRect
			else:
				var textured := backdrop as TextureRect
				screen_space = screen_space and textured != null \
					and textured.texture is GradientTexture2D \
					and (textured.texture as GradientTexture2D).fill == GradientTexture2D.FILL_RADIAL
			_expect(screen_space, "%s must ship the screen-space darken backdrop" % key, errors)
			if scene.has_method("finish"):
				scene.call("finish", "cancel")
			scene.queue_free()
			await process_frame
	Accessibility.apply_snapshot(root, Accessibility.default_snapshot())


func _check_negative_probes(manifest: Dictionary, profile: Dictionary, class_manifest: Dictionary, errors: Array[String]) -> void:
	var missing_mode := manifest.duplicate(true)
	(missing_mode.get("presentation_modes", []) as Array).remove_at(0)
	_expect(not declaration_violations(missing_mode, profile).is_empty(), "a missing presentation mode must fail closed", errors)

	var missing_weapon := manifest.duplicate(true)
	(missing_weapon.get("canonical_weapon_ids", []) as Array).remove_at(0)
	_expect(not declaration_violations(missing_weapon, profile).is_empty(), "a missing canonical weapon must fail closed", errors)

	var missing_viewport := manifest.duplicate(true)
	(missing_viewport.get("viewports", []) as Array).remove_at(0)
	_expect(not declaration_violations(missing_viewport, profile).is_empty(), "a missing viewport must fail closed", errors)

	var wrong_viewport := manifest.duplicate(true)
	var wrong_record := (wrong_viewport.get("viewports", []) as Array)[0] as Dictionary
	wrong_record["width"] = int(wrong_record.get("width", 0)) - 1
	_expect(not declaration_violations(wrong_viewport, profile).is_empty(), "a wrong declared viewport size must fail closed", errors)

	var flipped_mode := manifest.duplicate(true)
	var flipped_sample := (flipped_mode.get("samples", []) as Array)[0] as Dictionary
	(flipped_sample.get("accessibility", {}) as Dictionary)[Accessibility.REDUCED_MOTION_KEY] = not bool((flipped_sample.get("accessibility", {}) as Dictionary).get(Accessibility.REDUCED_MOTION_KEY, false))
	_expect(not coverage_violations(flipped_mode, class_manifest).is_empty() and not attestation_violations(flipped_mode).is_empty(), "a flipped mode record must fail closed", errors)

	var fabricated := manifest.duplicate(true)
	(fabricated.get("capture", {}) as Dictionary)["method"] = "fabricated nonempty provenance"
	_expect(not attestation_violations(fabricated).is_empty(), "fabricated provenance must fail closed", errors)

	var unpinned := manifest.duplicate(true)
	(unpinned.get("source", {}) as Dictionary)["commit_sha"] = "not-a-sha"
	_expect(not declaration_violations(unpinned, profile).is_empty(), "an unpinned capture source must fail closed", errors)

	var unknown_source := manifest.duplicate(true)
	(unknown_source.get("source", {}) as Dictionary)["commit_sha"] = "0".repeat(SHA1_LENGTH)
	_expect(not declaration_violations(unknown_source, profile).is_empty(), "an unknown 40-hex source commit must fail closed", errors)

	var wrong_tree := manifest.duplicate(true)
	(wrong_tree.get("source", {}) as Dictionary)["tree_sha"] = "0".repeat(SHA1_LENGTH)
	_expect(not declaration_violations(wrong_tree, profile).is_empty(), "a tree not owned by the source commit must fail closed", errors)

	var source_sha := str((manifest.get("source", {}) as Dictionary).get("commit_sha", ""))
	var old_ru := _source_file_text(source_sha, "data/ultimates/text/ru.json")
	var current_ru := FileAccess.get_file_as_string("res://data/ultimates/text/ru.json")
	## Build the allowed edits from the capture source itself so the positive
	## cases hold for any source, including one captured on the current tree.
	var corrected_ru := JSON.parse_string(old_ru) as Dictionary
	var corrected_profiles := corrected_ru["profiles"] as Dictionary
	var corrected_key := str(corrected_profiles.keys()[0])
	(corrected_profiles[corrected_key] as Dictionary)["description"] += " Уточнение."
	_expect(_is_capture_inert_ru_text(source_sha, JSON.stringify(corrected_ru, "", false)),
		"description-only Russian text correction must leave capture applicable", errors)
	var changed_title := JSON.parse_string(current_ru) as Dictionary
	var changed_profiles := changed_title["profiles"] as Dictionary
	var first_key := str(changed_profiles.keys()[0])
	(changed_profiles[first_key] as Dictionary)["title"] += " changed"
	_expect(not _is_capture_inert_ru_text(source_sha, JSON.stringify(changed_title, "", false)),
		"a changed ultimate title must stale the capture", errors)
	var removed_profile := JSON.parse_string(current_ru) as Dictionary
	(removed_profile["profiles"] as Dictionary).erase(first_key)
	_expect(not _is_capture_inert_ru_text(source_sha, JSON.stringify(removed_profile, "", false)),
		"a missing ultimate profile must stale the capture", errors)
	var empty_description := JSON.parse_string(current_ru) as Dictionary
	((empty_description["profiles"] as Dictionary)[first_key] as Dictionary)["description"] = ""
	_expect(not _is_capture_inert_ru_text(source_sha, JSON.stringify(empty_description, "", false)),
		"an empty ultimate description must stale the capture", errors)
	_check_ru_text_visibility(old_ru, current_ru, errors)
	_expect(not _is_evidence_only_path("scripts/ultimates/presentation/contact_sheet_beats_contract.gd", source_sha),
		"an ultimate runtime/tooling edit must make the capture stale", errors)
	_expect(not _is_evidence_only_path("scenes/vfx/ultimates/assassin/changed_scene.tscn", source_sha),
		"a assassin scene edit must make the capture stale", errors)
	_expect(_is_evidence_only_path("assets/marketing/fantasydisk_031_announcement.png.import", source_sha),
		"the release poster import sidecar must leave the capture applicable", errors)
	_expect(_is_evidence_only_path("assets/marketing/fantasydisk_032_announcement.png.import", source_sha),
		"the 0.3.2 release poster import sidecar must leave the capture applicable", errors)
	_expect(not _is_evidence_only_path("assets/marketing/fantasydisk_033_announcement.png", source_sha),
		"a poster for another release must not be exempted", errors)
	_expect(not _is_evidence_only_path("docs/design/references/release_0_3_3/layout.json", source_sha),
		"another release reference directory must not be exempted", errors)
	_expect(not _is_evidence_only_path("assets/marketing/unrelated_poster.png.import", source_sha),
		"an unrelated import sidecar must not be exempted", errors)
	_expect(_is_evidence_only_path("scenes/vfx/ultimates/guitarist/GuitaristBassGuitarHellSubwoofer.tscn", source_sha),
		"an unrelated class scene must not stale the capture", errors)
	var old_project := _source_file_text(source_sha, "project.godot")
	var current_project := FileAccess.get_file_as_string("res://project.godot")
	_expect(_is_release_only_content("project.godot", old_project, current_project),
		"the release version alone must leave the capture applicable", errors)
	_expect(not _is_release_only_content("project.godot", old_project,
		current_project + "\n[rendering]\nrenderer/rendering_method=\"gl_compatibility\"\n"),
		"an unexpected project setting must make the capture stale", errors)
	var old_notes := _source_file_text(source_sha, "scripts/patch_notes_data.gd")
	var current_notes := FileAccess.get_file_as_string("res://scripts/patch_notes_data.gd")
	const NOTES_MARKER := "const PATCH_NOTES := [\n"
	var notes_split := old_notes.find(NOTES_MARKER) + NOTES_MARKER.length()
	var added_notes := old_notes.substr(0, notes_split) \
		+ "\t{\n\t\t\"version\": \"9.9.9\",\n\t\t\"date\": \"2099-01-01\",\n\t\t\"highlights\": [\n" \
		+ "\t\t\t\"Проверочный пункт.\",\n\t\t],\n\t},\n" + old_notes.substr(notes_split)
	_expect(_is_release_only_content("scripts/patch_notes_data.gd", old_notes, added_notes),
		"a leading text-only patch notes entry must leave the capture applicable", errors)
	_expect(not _is_release_only_content("scripts/patch_notes_data.gd", old_notes,
		current_notes + "\nfunc unexpected_runtime_change() -> void:\n\tpass\n"),
		"a patch notes code edit must make the capture stale", errors)

	var stale_source := manifest.duplicate(true)
	var stale_output: Array = []
	var source_base_sha := str((manifest.get("source", {}) as Dictionary).get("base_sha", ""))
	if OS.execute("git", ["rev-parse", "%s^{commit}" % source_base_sha], stale_output, true) == 0:
		var stale_sha := "".join(stale_output).strip_edges()
		stale_output.clear()
		if OS.execute("git", ["rev-parse", "%s^{tree}" % stale_sha], stale_output, true) == 0:
			(stale_source.get("source", {}) as Dictionary)["commit_sha"] = stale_sha
			(stale_source.get("source", {}) as Dictionary)["tree_sha"] = "".join(stale_output).strip_edges()
			_expect(not declaration_violations(stale_source, profile).is_empty(), "a stale but valid source commit must fail closed", errors)

	var missing_key := manifest.duplicate(true)
	(missing_key.get("samples", []) as Array).remove_at(0)
	_expect(not coverage_violations(missing_key, class_manifest).is_empty(), "a missing weapon/mode/viewport/beat key must fail closed", errors)

	var wrong_scene := manifest.duplicate(true)
	((wrong_scene.get("samples", []) as Array)[0] as Dictionary)["presentation_scene"] = "res://scenes/vfx/ultimates/assassin/NotShipped.tscn"
	_expect(not coverage_violations(wrong_scene, class_manifest).is_empty(), "a sample that names an unshipped scene must fail closed", errors)

	var missing_time_dip := manifest.duplicate(true)
	for raw_sample in missing_time_dip.get("samples", []) as Array:
		var sample := raw_sample as Dictionary
		if str(sample.get("weapon_id", "")) == "chakrams" and str(sample.get("mode", "")) == "normal" and str(sample.get("beat", "")) == "active":
			(sample.get("presentation_state", {}) as Dictionary)["minimum_time_scale_observed"] = 1.0
			break
	_expect(not coverage_violations(missing_time_dip, class_manifest).is_empty(), "a declaration-only Chakrams time-scale dip must fail closed", errors)

	var occluded := manifest.duplicate(true)
	((occluded.get("samples", []) as Array)[0] as Dictionary)["hud_bands_clear"] = false
	_expect(not readability_violations(occluded, class_manifest).is_empty(), "an occluded HUD band must fail closed", errors)

	var over_cap := manifest.duplicate(true)
	((over_cap.get("samples", []) as Array)[0] as Dictionary)["effect_box_ratio"] = 0.99
	_expect(not readability_violations(over_cap, class_manifest).is_empty(), "coverage over the declared cap must fail closed", errors)

	var flashed := manifest.duplicate(true)
	((flashed.get("samples", []) as Array)[0] as Dictionary)["flash_pixel_ratio"] = 0.8
	_expect(not readability_violations(flashed, class_manifest).is_empty(), "a full-screen flash must fail closed", errors)

	var empty_crowd := manifest.duplicate(true)
	for raw_sample in empty_crowd.get("samples", []) as Array:
		var sample := raw_sample as Dictionary
		if str(sample.get("mode", "")) == "crowded":
			sample["hazards_in_frame"] = 1
			break
	_expect(not readability_violations(empty_crowd, class_manifest).is_empty(), "a crowded capture below the declared crowd cap must fail closed", errors)

	var retimed := manifest.duplicate(true)
	((retimed.get("samples", []) as Array)[0] as Dictionary)["beat_seconds"] = 9.0
	_expect(not readability_violations(retimed, class_manifest).is_empty(), "a sample taken past its declared beat must fail closed", errors)

	var clock_drifted := manifest.duplicate(true)
	(((clock_drifted.get("samples", []) as Array)[0] as Dictionary).get("presentation_state", {}) as Dictionary)["elapsed_seconds"] = 9.0
	_expect(not readability_violations(clock_drifted, class_manifest).is_empty(), "a frame whose live scene clock drifted past its declared beat must fail closed", errors)

	var first_sheet := (manifest.get("sheets", []) as Array)[0] as Dictionary
	var real_path := "res://%s" % str(first_sheet.get("path", ""))
	_expect(not png_violations(real_path, Vector2i(1, 1)).is_empty(), "a wrong PNG dimension must fail closed", errors)
	_expect(png_violations("res://docs/design/reference-assets-lfs/ultimate-certification/assassin/absent.png", Vector2i(8, 8)).has("missing"), "a missing PNG must fail closed", errors)

	var wrong_hash := manifest.duplicate(true)
	((wrong_hash.get("sheets", []) as Array)[0] as Dictionary)["sha256"] = "0".repeat(SHA256_LENGTH)
	_expect(not _sheet_violations(wrong_hash).is_empty(), "a wrong sheet content hash must fail closed", errors)

	var relabeled := manifest.duplicate(true)
	var relabeled_sheet := (relabeled.get("sheets", []) as Array)[0] as Dictionary
	relabeled_sheet["viewport"] = "648p" if str(relabeled_sheet.get("viewport", "")) != "648p" else "720p"
	_expect(not _sheet_violations(relabeled).is_empty(), "a relabeled sheet dimension must fail closed", errors)

	var pointer := FileAccess.open(POINTER_FIXTURE_PATH, FileAccess.WRITE)
	if pointer == null:
		errors.append("cannot write the LFS-pointer negative fixture")
		return
	pointer.store_string("%s\noid sha256:%s\nsize 1\n" % [LFS_POINTER_PREFIX, "0".repeat(SHA256_LENGTH)])
	pointer.close()
	_expect(
		png_violations(POINTER_FIXTURE_PATH, Vector2i(1152, 648)).has("lfs_pointer"),
		"an unsmudged LFS pointer must fail closed",
		errors
	)
	DirAccess.remove_absolute(ProjectSettings.globalize_path(POINTER_FIXTURE_PATH))


func _profile_weapon_ids(profile: Dictionary) -> Array[String]:
	var ids: Array[String] = []
	for raw_entry in profile.get("profiles", []) as Array:
		ids.append(str((raw_entry as Dictionary).get("weapon_id", "")))
	return ids


func _weapons_by_id(class_manifest: Dictionary) -> Dictionary:
	var weapons := {}
	for raw_weapon in class_manifest.get("weapons", []) as Array:
		var weapon := raw_weapon as Dictionary
		weapons[str(weapon.get("weapon_id", ""))] = weapon
	return weapons


func _scene_paths(class_manifest: Dictionary) -> Dictionary:
	var scenes := {}
	for weapon_id in _weapons_by_id(class_manifest):
		var weapon := _weapons_by_id(class_manifest)[weapon_id] as Dictionary
		scenes[weapon_id] = str(weapon.get("scene_path", ""))
	return scenes


func _viewports_by_id(manifest: Dictionary) -> Dictionary:
	var viewports := {}
	for raw_viewport in manifest.get("viewports", []) as Array:
		var viewport := raw_viewport as Dictionary
		viewports[str(viewport.get("id", ""))] = viewport
	return viewports


func _capture_mode_ids() -> Array[String]:
	var ids: Array[String] = []
	for raw_mode in Capture.MODES:
		ids.append(str((raw_mode as Dictionary)["id"]))
	return ids


func _capture_mode(mode_id: String) -> Dictionary:
	for raw_mode in Capture.MODES:
		var mode := raw_mode as Dictionary
		if str(mode.get("id", "")) == mode_id:
			return mode
	return {}


func _string_array(value: Variant) -> Array[String]:
	var items: Array[String] = []
	if value is Array:
		for entry in value as Array:
			items.append(str(entry))
	return items


func _is_hex(value: String, length: int) -> bool:
	if value.length() != length:
		return false
	for character in value:
		if not "0123456789abcdef".contains(character):
			return false
	return true


func _expect(condition: bool, message: String, errors: Array[String]) -> void:
	if not condition:
		errors.append(message)


func _load_json(path: String, errors: Array[String]) -> Dictionary:
	if not FileAccess.file_exists(path):
		errors.append("%s is missing" % path)
		return {}
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if not parsed is Dictionary:
		errors.append("%s must contain a JSON object" % path)
		return {}
	return parsed as Dictionary


func _finish(errors: Array[String]) -> void:
	if errors.is_empty():
		print("FAN-3942 Assassin certification capture package: PASS")
		quit(0)
		return
	for error in errors:
		push_error("FAN-3942 Assassin certification capture package: %s" % error)
	quit(1)
