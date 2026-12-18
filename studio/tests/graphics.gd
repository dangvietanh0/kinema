extends Control
## Graphics workstream suite: renderer risk state, effective profiles,
## capability unlock and the settings graphics risk controls.
##
## Everything here is pure state and UI-tree inspection. No test claims a GPU
## effect ran on a device; the persistence tests write the real preference path
## and restore it before the suite ends.

const GfxScript = preload("res://src/core/gfx.gd")
const SettingsPanelScript = preload("res://src/ui/settings_panel.gd")
const EditorAppScript = preload("res://src/app/editor.gd")

var _failures: Array[String] = []
var _oks := 0
var _saved_prefs := ""
var _had_prefs := false


func _check(condition: bool, message: String) -> void:
	if condition:
		_oks += 1
		print("GRAPHICS OK: " + message)
	else:
		_failures.append(message)
		printerr("GRAPHICS FAIL: " + message)


## Vulkan only guarantees 1x/4x MSAA and Mali exposes exactly that. A 2x
## target is silently created with one sample while Forward+ still resolves it,
## which faulted Mali GPUs. 2x/8x must never reach a mobile Vulkan backend.
func _test_safe_msaa() -> void:
	for platform in ["Android", "iOS"]:
		# Mobile renderer: real on-tile MSAA, but only the guaranteed 4x.
		_check(Gfx.msaa_mode_for(1, "view", platform, "mobile") == Viewport.MSAA_DISABLED,
			"%s mobile: 2x in the live view falls back to no MSAA (FXAA)" % platform)
		_check(Gfx.msaa_mode_for(1, "capture", platform, "mobile") == Viewport.MSAA_4X,
			"%s mobile: 2x in a capture becomes the guaranteed 4x" % platform)
		_check(Gfx.msaa_mode_for(3, "capture", platform, "mobile") == Viewport.MSAA_4X,
			"%s mobile: 8x clamps to the guaranteed 4x" % platform)
		_check(Gfx.msaa_mode_for(0, "capture", platform, "mobile") == Viewport.MSAA_DISABLED,
			"%s mobile: off stays off" % platform)
		# Forward+ on a phone never allocates MSAA targets: FXAA everywhere.
		for idx in [1, 2, 3]:
			for purpose in ["view", "capture"]:
				_check(Gfx.msaa_mode_for(idx, purpose, platform, "forward_plus") == Viewport.MSAA_DISABLED,
					"%s forward_plus: MSAA index %d (%s) allocates no MSAA target" % [platform, idx, purpose])
				_check(Gfx.uses_fxaa_for(idx, purpose, platform, "forward_plus"),
					"%s forward_plus: MSAA index %d (%s) is served by FXAA" % [platform, idx, purpose])
		_check(not Gfx.uses_fxaa_for(0, "capture", platform, "forward_plus"),
			"%s forward_plus: anti-aliasing off stays off" % platform)
		_check(Gfx.msaa_label(2, platform, "forward_plus") == "FXAA" and Gfx.msaa_label(2, platform, "mobile") == "4×",
			"%s: the Samples labels name what each backend really allocates" % platform)
		# VoxelGI is a Forward+ high-end feature on phones.
		_check(not Gfx.uses_voxel_gi_for(platform, "forward_plus", "auto", false, true),
			"%s forward_plus: GI never routes through VoxelGI without the high-end switch" % platform)
		_check(Gfx.uses_voxel_gi_for(platform, "forward_plus", "auto", true, true),
			"%s forward_plus: the high-end switch allows VoxelGI" % platform)
		_check(not Gfx.uses_voxel_gi_for(platform, "mobile", "voxel", true, true),
			"%s mobile renderer: VoxelGI is never created (the backend ignores it)" % platform)
	_check(Gfx.msaa_mode_for(1, "view", "Android", "gl_compatibility") == Viewport.MSAA_2X,
		"Compatibility (OpenGL) keeps 2x, the GL driver clamps samples itself")
	_check(Gfx.msaa_mode_for(1, "view", "Windows", "forward_plus") == Viewport.MSAA_2X,
		"desktop Forward+ keeps 2x")
	_check(Gfx.uses_voxel_gi_for("Windows", "forward_plus", "voxel", false, true)
			and not Gfx.uses_voxel_gi_for("Windows", "forward_plus", "voxel", false, false),
		"desktop Forward+ keeps VoxelGI when GI is on, and drops it when GI is off")
	var editor_view_source := FileAccess.get_file_as_string("res://src/viewport/editor_view.gd")
	var gfx_source := FileAccess.get_file_as_string("res://src/core/gfx.gd")
	_check(not editor_view_source.contains("MSAA_MODES[") and not gfx_source.contains("msaa_3d = MSAA_MODES["),
		"no viewport assigns a raw MSAA_MODES entry; every path goes through msaa_mode_for()")


func _ready() -> void:
	await get_tree().process_frame
	_had_prefs = FileAccess.file_exists(Gfx.PATH)
	if _had_prefs:
		_saved_prefs = FileAccess.get_file_as_string(Gfx.PATH)

	_test_defaults_and_persistence()
	_test_begin_risk_boot()
	_test_enable_and_disable()
	_test_risk_profile()
	_test_capabilities()
	_test_safe_msaa()
	_test_settings_risk_ui()
	_test_render_session_guard()
	_test_forward_plus_memory_settings()
	_test_spot_gi_guard()
	_test_gpu_diagnostics()
	_test_isolation_switches()

	_restore_preferences()
	var status := "PASS" if _failures.is_empty() else "FAIL"
	print("GRAPHICS %s (%d OK, %d FAIL)" % [status, _oks, _failures.size()])
	if not _failures.is_empty():
		for failure in _failures:
			printerr("  - " + failure)
	print("SUITE RESULT: %s" % status)
	get_tree().quit(0 if _failures.is_empty() else 1)


# -------------------------------------------------------------------------
# Helpers
# -------------------------------------------------------------------------

func _write_prefs(data: Dictionary) -> void:
	var file := FileAccess.open(Gfx.PATH, FileAccess.WRITE)
	file.store_string(JSON.stringify(data, "  "))
	file.close()


func _restore_preferences() -> void:
	if _had_prefs:
		var file := FileAccess.open(Gfx.PATH, FileAccess.WRITE)
		file.store_string(_saved_prefs)
		file.close()
	else:
		DirAccess.remove_absolute(ProjectSettings.globalize_path(Gfx.PATH))
	_reset_risk()


func _reset_risk(enabled: bool = false, boot: String = "idle", last_error: String = "") -> void:
	Gfx.risk_enabled = enabled
	Gfx.risk_boot = boot
	Gfx.risk_last_error = last_error
	Gfx.render_session = ""


func _fresh_gfx():
	var node = GfxScript.new()
	return node


# -------------------------------------------------------------------------
# Persisted state
# -------------------------------------------------------------------------

func _test_defaults_and_persistence() -> void:
	print("GRAPHICS STEP: risk state persistence")
	var fresh = _fresh_gfx()
	var data: Dictionary = fresh.to_dict()
	_check(bool(data.get("risk_enabled", true)) == false, "risk is disabled by default")
	_check(str(data.get("risk_boot", "")) == "idle", "risk boot is idle by default")
	_check(str(data.get("risk_last_error", "missing")) == "", "risk error is empty by default")
	fresh.free()

	_write_prefs({"preset": "balanced"})
	fresh = _fresh_gfx()
	fresh.load_preferences()
	_check(not bool(fresh.risk_enabled), "missing risk_enabled keeps the safe default")
	_check(str(fresh.risk_boot) == "idle", "missing risk_boot keeps the safe default")
	_check(str(fresh.risk_last_error) == "", "missing risk_last_error keeps the safe default")
	fresh.free()

	_write_prefs({"risk_enabled": true, "risk_boot": "sideways", "risk_last_error": "kept"})
	fresh = _fresh_gfx()
	fresh.load_preferences()
	_check(str(fresh.risk_boot) == "idle", "an unknown risk_boot normalizes to idle")
	_check(bool(fresh.risk_enabled), "a stored risk_enabled survives the reload")
	_check(str(fresh.risk_last_error) == "kept", "a stored risk_last_error survives the reload")
	fresh.free()

	_write_prefs({"risk_enabled": true, "risk_boot": "probing", "risk_last_error": ""})
	fresh = _fresh_gfx()
	fresh.load_preferences()
	_check(str(fresh.risk_boot) == "probing", "a probing boot survives a reload for startup")
	fresh.free()


# -------------------------------------------------------------------------
# Boot decision table
# -------------------------------------------------------------------------

func _test_begin_risk_boot() -> void:
	print("GRAPHICS STEP: risk boot decision table")
	_reset_risk(true, "idle", "")
	var decision: Dictionary = Gfx.begin_risk_boot("Android", "forward_plus")
	_check(str(decision.get("action", "")) == "probe", "an enabled Android Forward+ boot probes")
	_check(str(decision.get("boot", "")) == "probing", "a probe serializes probing before any profile applies")
	_check(str(decision.get("reason", "missing")) == "", "a fresh probe has no error reason")

	_reset_risk(true, "probing", "")
	decision = Gfx.begin_risk_boot("Android", "forward_plus")
	_check(str(decision.get("action", "")) == "revert", "a probing boot from the previous launch reverts")
	_check(str(decision.get("boot", "")) == "idle", "a revert returns the boot state to idle")
	_check(not bool(decision.get("risk_enabled", true)), "a revert disables the risk switch")
	_check(str(decision.get("reason", "")).contains("previous launch did not reach the editor"), "a revert explains the previous launch")

	_reset_risk(false, "probing", "")
	decision = Gfx.begin_risk_boot("Android", "forward_plus")
	_check(str(decision.get("action", "")) == "clear", "a probing boot with the switch off clears")
	_check(str(decision.get("boot", "")) == "idle", "a clear returns the boot state to idle")
	_check(str(decision.get("reason", "missing")) == "", "a clear has no scary reason")

	_reset_risk(true, "idle", "")
	decision = Gfx.begin_risk_boot("Android", "mobile")
	_check(str(decision.get("action", "")) == "none", "Mobile running never arms a probe")
	_check(str(decision.get("boot", "")) == "idle", "Mobile running keeps the boot state idle")
	_check(bool(decision.get("risk_enabled", false)), "Mobile running keeps the stored risk switch")

	_reset_risk(true, "idle", "")
	decision = Gfx.begin_risk_boot("Linux", "forward_plus")
	_check(str(decision.get("action", "")) == "none", "desktop never arms a risk probe")



# -------------------------------------------------------------------------
# Enable, disable and confirmation
# -------------------------------------------------------------------------

func _test_enable_and_disable() -> void:
	print("GRAPHICS STEP: risk enable and disable")
	_reset_risk(false, "idle", "")
	_check(Gfx.risk_supported("Android"), "risk is supported on Android")
	_check(Gfx.risk_supported("iOS"), "risk is supported on iOS")
	_check(not Gfx.risk_supported("Linux"), "risk is unsupported on Linux")

	_reset_risk(false, "idle", "")
	_check(not Gfx.risk_active("Android", "forward_plus"), "risk is inactive with the switch off")
	_reset_risk(true, "proven", "")
	_check(Gfx.risk_active("Android", "forward_plus"), "risk is active on Android Forward+")
	_check(not Gfx.risk_active("Android", "mobile"), "risk is inactive while Mobile runs")
	_check(not Gfx.risk_active("Linux", "forward_plus"), "risk is inactive on desktop")

	_write_prefs({"risk_enabled": false, "risk_boot": "idle", "risk_last_error": ""})
	_reset_risk(false, "idle", "")
	_check(Gfx.enable_risk("Android", "forward_plus"), "enabling risk on Android Forward+ succeeds")
	var serialized: Dictionary = Gfx.to_dict()
	_check(bool(serialized.get("risk_enabled", false)), "enable serializes risk_enabled")
	_check(str(serialized.get("risk_boot", "")) == "probing", "enable serializes probing before the profile applies")
	_check(str(serialized.get("risk_last_error", "missing")) == "", "enable clears the previous error")
	Gfx.confirm_risk_probe()
	_check(str(Gfx.to_dict().get("risk_boot", "")) == "proven", "confirming the probe proves the boot")

	_reset_risk(false, "idle", "")
	_check(Gfx.enable_risk("Android", "mobile"), "enabling risk while Mobile runs is allowed")
	_check(str(Gfx.to_dict().get("risk_boot", "")) == "idle", "Mobile never arms a probe")

	_reset_risk(true, "proven", "previous revert")
	Gfx.disable_risk()
	_check(not Gfx.risk_enabled, "disable turns the switch off")
	_check(str(Gfx.risk_boot) == "idle", "disable returns the boot state to idle")
	_check(str(Gfx.risk_last_error) == "previous revert", "disable keeps the previous error explanation")

	_reset_risk(true, "probing", "")
	Gfx.mark_renderer_ready()
	_check(str(Gfx.risk_boot) == "proven", "reaching the editor proves a probing boot")


# -------------------------------------------------------------------------
# Risk-aware profiles and capabilities
# -------------------------------------------------------------------------

const PROFILE_KEYS := ["msaa", "taa", "ssao", "ssil", "ssr", "glow", "volumetric_fog",
	"shadow_quality", "shadow_distance", "shadow_splits", "scale_3d", "max_fps"]


func _snapshot_quality() -> Dictionary:
	return {
		"msaa": Gfx.msaa,
		"taa": Gfx.taa,
		"ssao": Gfx.ssao,
		"ssil": Gfx.ssil,
		"ssr": Gfx.ssr,
		"glow": Gfx.glow,
		"volumetric_fog": Gfx.volumetric_fog,
		"shadow_quality": Gfx.shadow_quality,
		"shadow_distance": Gfx.shadow_distance,
		"shadow_splits": Gfx.shadow_splits,
		"scale_3d": Gfx.scale_3d,
		"max_fps": Gfx.max_fps,
	}


func _restore_quality(state: Dictionary) -> void:
	for key in state.keys():
		Gfx.set(key, state[key])


func _apply_stored_maximum() -> void:
	Gfx.msaa = 3
	Gfx.taa = true
	Gfx.ssil = true
	Gfx.ssr = true
	Gfx.volumetric_fog = true
	Gfx.shadow_quality = 3
	Gfx.shadow_distance = 100.0
	Gfx.shadow_splits = 4
	Gfx.scale_3d = 1.0
	Gfx.max_fps = 120


func _same_profile(a: Dictionary, b: Dictionary) -> bool:
	for key in PROFILE_KEYS:
		if a.get(key) != b.get(key):
			return false
	return true


func _test_risk_profile() -> void:
	print("GRAPHICS STEP: risk-aware profile")
	var saved := _snapshot_quality()
	_apply_stored_maximum()

	var clamped: Dictionary = Gfx.risk_profile("Android", "forward_plus", false)
	_check(not bool(clamped["taa"]), "the clamped profile keeps TAA off")
	_check(not bool(clamped["ssil"]), "the clamped profile keeps SSIL off")
	_check(not bool(clamped["ssr"]), "the clamped profile keeps SSR off")
	_check(not bool(clamped["volumetric_fog"]), "the clamped profile keeps fog off")
	_check(int(clamped["msaa"]) <= 1, "the clamped profile caps MSAA at 2x")
	_check(float(clamped["scale_3d"]) <= 0.85, "the clamped profile caps 3D scale at 85%")
	_check(int(clamped["shadow_quality"]) <= 2, "the clamped profile caps shadows at High")
	_check(float(clamped["shadow_distance"]) <= 40.0, "the clamped profile caps shadow distance at 40 m")
	_check(int(clamped["shadow_splits"]) <= 2, "the clamped profile caps cascades at 2")
	_check(int(clamped["max_fps"]) <= 60, "the clamped profile caps FPS at 60")

	var unlocked: Dictionary = Gfx.risk_profile("Android", "forward_plus", true)
	_check(_same_profile(unlocked, _snapshot_quality()), "the risk-on profile returns the stored maximum values")
	_check(bool(unlocked["taa"]) and bool(unlocked["ssil"]) and bool(unlocked["ssr"]) and bool(unlocked["volumetric_fog"]), "the risk-on profile keeps high-end effects on")
	_check(int(unlocked["msaa"]) == 3, "the risk-on profile allows 8x MSAA")
	_check(float(unlocked["scale_3d"]) == 1.0, "the risk-on profile allows a full 3D scale")
	_check(int(unlocked["shadow_quality"]) == 3, "the risk-on profile allows Ultra shadows")
	_check(float(unlocked["shadow_distance"]) == 100.0, "the risk-on profile allows 100 m shadows")
	_check(int(unlocked["shadow_splits"]) == 4, "the risk-on profile allows 4 cascades")
	_check(int(unlocked["max_fps"]) == 120, "the risk-on profile allows 120 fps")

	var desktop_on: Dictionary = Gfx.risk_profile("Linux", "forward_plus", true)
	var desktop_off: Dictionary = Gfx.risk_profile("Linux", "forward_plus", false)
	_check(_same_profile(desktop_on, desktop_off), "desktop Forward+ is identical in both risk states")
	_check(_same_profile(desktop_on, _snapshot_quality()), "desktop Forward+ keeps the stored values")

	var mobile: Dictionary = Gfx.risk_profile("Android", "mobile", true)
	_check(_same_profile(mobile, _snapshot_quality()), "the Mobile backend keeps the stored values")

	_check(_same_profile(Gfx.safe_forward_plus_profile("Android", "forward_plus", false), clamped), "safe_forward_plus_profile delegates the risk-off profile")
	_check(_same_profile(Gfx.safe_forward_plus_profile("Android", "forward_plus", true), unlocked), "safe_forward_plus_profile delegates the risk-on profile")

	_restore_quality(saved)


func _test_capabilities() -> void:
	print("GRAPHICS STEP: risk-aware capabilities")
	var clamped: Dictionary = Gfx.capabilities_for("forward_plus", "Android", false)
	_check(not bool(clamped.get("taa", true)), "clamped mobile caps keep TAA off")
	_check(not bool(clamped.get("ssil", true)), "clamped mobile caps keep SSIL off")
	_check(not bool(clamped.get("ssr", true)), "clamped mobile caps keep SSR off")
	_check(not bool(clamped.get("volumetric_fog", true)), "clamped mobile caps keep fog off")
	_check(int(clamped.get("msaa_cap", 0)) == 1, "clamped mobile caps keep 2x MSAA")
	_check(float(clamped.get("scale_3d_cap", 1.0)) == 0.85, "clamped mobile caps keep the 85% scale")
	_check(int(clamped.get("shadow_quality_cap", 0)) == 2, "clamped mobile caps keep High shadows")
	_check(int(clamped.get("max_fps_cap", 0)) == 60, "clamped mobile caps keep the 60 fps cap")
	_check(bool(clamped.get("mobile_safe", false)), "clamped mobile caps stay mobile-safe")
	_check(not bool(clamped.get("risk_unlocked", true)), "clamped mobile caps report no risk unlock")

	var unlocked: Dictionary = Gfx.capabilities_for("forward_plus", "Android", true)
	_check(bool(unlocked.get("taa", false)) and bool(unlocked.get("ssil", false)) and bool(unlocked.get("ssr", false)) and bool(unlocked.get("volumetric_fog", false)), "risk unlocks every Forward+ effect")
	_check(int(unlocked.get("msaa_cap", 0)) == 3, "risk unlocks 8x MSAA")
	_check(float(unlocked.get("scale_3d_cap", 0.0)) == 1.0, "risk unlocks the full 3D scale")
	_check(int(unlocked.get("shadow_quality_cap", 0)) == 3, "risk unlocks Ultra shadows")
	_check(int(unlocked.get("max_fps_cap", 0)) == 120, "risk unlocks 120 fps")
	_check(bool(unlocked.get("mobile_safe", false)), "risk still reports the mobile hardware")
	_check(bool(unlocked.get("risk_unlocked", false)), "risk reports the unlock")
	_check(str(unlocked.get("risk_reason", "")) == "High-end effects are on. Stability is not guaranteed.", "risk reports the exact stability reason")

	var desktop_on: Dictionary = Gfx.capabilities_for("forward_plus", "Linux", true)
	var desktop_off: Dictionary = Gfx.capabilities_for("forward_plus", "Linux", false)
	_check(desktop_on == desktop_off, "desktop capabilities are identical in both risk states")
	var mobile_backend: Dictionary = Gfx.capabilities_for("mobile", "Android", true)
	_check(not bool(mobile_backend.get("risk_unlocked", true)), "the Mobile backend reports no Forward+ unlock")


# -------------------------------------------------------------------------
# Settings risk controls
# -------------------------------------------------------------------------

func _test_settings_risk_ui() -> void:
	print("GRAPHICS STEP: settings risk controls")
	var panel = SettingsPanelScript.new()
	_reset_risk(false, "idle", "")
	var forward_off: Dictionary = panel.risk_card_state("Android", "forward_plus")
	_check(bool(forward_off.get("visible", false)), "the risk card is visible on Android")
	_check(not bool(forward_off.get("toggle_on", true)), "the toggle is off when risk is off")
	_check(not bool(forward_off.get("restore_visible", true)), "restore is hidden when risk is off")
	_check(str(forward_off.get("hint", "")) == "Clamped on Android Forward+ for stability.", "the clamped hint is exact")
	_check(str(forward_off.get("warning", "missing")) == "", "risk off shows no warning")
	_check(str(forward_off.get("renderer_note", "")) == "Experimental on Android: high-end Forward+ effects are clamped for stability.", "risk off keeps the renderer note")

	_reset_risk(true, "proven", "")
	var forward_on: Dictionary = panel.risk_card_state("Android", "forward_plus")
	_check(bool(forward_on.get("toggle_on", false)), "the toggle follows risk_enabled")
	_check(bool(forward_on.get("restore_visible", false)), "restore is visible when risk is on")
	_check(str(forward_on.get("hint", "")) == "High-end · risk accepted", "the unlocked hint is exact")
	_check(str(forward_on.get("warning", "")).contains("High-end effects are on. Stability is not guaranteed."), "the active warning is exact")

	var mobile_on: Dictionary = panel.risk_card_state("Android", "mobile")
	_check(str(mobile_on.get("warning", "")) == "High-end effects apply when Forward+ is running.", "Mobile explains when the high-end profile applies")
	_check(str(mobile_on.get("renderer_note", "")) == "Experimental on Android: high-end effects follow your risk setting.", "risk on changes the renderer note")

	var error_text := "High-end Forward+ effects were reverted because the previous launch did not reach the editor."
	_reset_risk(true, "proven", error_text)
	var with_error: Dictionary = panel.risk_card_state("Android", "forward_plus")
	_check(str(with_error.get("warning", "")).contains(error_text), "a previous revert is shown in the card")

	_reset_risk(false, "idle", "")
	var desktop: Dictionary = panel.risk_card_state("Linux", "forward_plus")
	_check(not bool(desktop.get("visible", true)), "the risk card is hidden on desktop")
	_check(str(desktop.get("warning", "missing")) == "", "desktop has no warning")

	var toggle: Button = panel.risk_toggle_button(forward_off)
	_check(toggle.name == "RiskToggle", "the toggle row is named RiskToggle")
	_check(toggle.custom_minimum_size.y >= 44.0, "the toggle row meets the 44 dp touch floor")
	_check(toggle.text == "High-end Forward+ effects", "the toggle title is exact")
	var emitted: Array = []
	panel.risk_change_requested.connect(func(on: bool) -> void: emitted.append(on))
	toggle.set_pressed_no_signal(true)
	toggle.emit_signal("toggled", true)
	_check(emitted == [true], "toggling on requests the confirmation instead of flipping")
	var restore: Button = panel.risk_restore_button()
	_check(restore.text == "Restore mobile-safe", "the restore label is exact")
	_check(restore.custom_minimum_size.x >= 96.0 and restore.custom_minimum_size.y >= 44.0, "restore is a 96x44 target")
	_check(restore.theme_type_variation != "PrimaryButton", "restore is a neutral action")
	emitted.clear()
	restore.emit_signal("pressed")
	_check(emitted == [false], "restore requests the mobile-safe profile")

	_check(EditorAppScript.RISK_CONFIRM_TITLE == "Enable high-end Forward+ effects?", "the confirmation title is exact")
	_check(EditorAppScript.RISK_CONFIRM_BODY == "Prodot Studio will run the real Forward+ feature set. Some Android GPUs crash or overheat with these effects. If the next launch fails to reach the editor, Prodot Studio returns to the mobile-safe profile automatically.", "the confirmation body is exact")
	var actions: Array = EditorAppScript.RISK_CONFIRM_ACTIONS
	_check(actions.size() == 2, "the confirmation has two actions")
	_check(str(actions[0].get("text", "")) == "Cancel", "the confirmation can be cancelled")
	_check(str(actions[1].get("text", "")) == "Enable risk", "the confirm action is Enable risk")
	_check(bool(actions[1].get("primary", false)), "Enable risk is the primary action")
	_check(not bool(actions[1].get("destructive", true)), "Enable risk is not styled destructive")

	_reset_risk(false, "idle", "")
	panel.free()

	# Task 5: Forward+ runtime optimizations & render optimization profiles.
	var gdict: Dictionary = Gfx.to_dict()
	for k in ["gi_half_res", "ssao_half_res", "shadow_16bit", "occlusion_culling", "lod_bias"]:
		_check(gdict.has(k), "Gfx.to_dict() persists Forward+ optimization '%s'" % k)
	_check(Prefs.get_value("render.opt_preset", "") in ["fast", "balanced", "full"],
		"Prefs exposes render.opt_preset")
	_check(Prefs.get_value("render.reuse_probe", null) != null,
		"Prefs exposes render.reuse_probe")
	_check(Gfx.has_method("render_optimization_profile"),
		"Gfx exposes render_optimization_profile()")
	if Gfx.has_method("render_optimization_profile"):
		var fast_p: Dictionary = Gfx.call("render_optimization_profile", "fast")
		var full_p: Dictionary = Gfx.call("render_optimization_profile", "full")
		_check(not bool(fast_p.get("gi", true)) and float(fast_p.get("scale", 1.0)) <= 0.75,
			"fast render optimization disables GI and lowers scale")
		_check(bool(full_p.get("shadows", false)) and is_equal_approx(float(full_p.get("scale", 0.0)), 1.0),
			"full render optimization preserves shadows and 100% scale")
	# Android Forward+ uses VoxelGI (auto) & BILINEAR scaling instead of Mali-crashing SDFGI/FSR.
	var prev_gi := Gfx.gi_enabled
	var prev_gi_mode := Gfx.gi_mode
	var prev_scale := Gfx.scale_3d
	Gfx.gi_enabled = true
	Gfx.gi_mode = "auto"
	Gfx.scale_3d = 0.85
	_check(Gfx.has_method("uses_sdfgi_for") and not bool(Gfx.call("uses_sdfgi_for", "Android", "forward_plus")),
		"Android Forward+ auto GI routes away from SDFGI compute clipmaps")
	_check(Gfx.has_method("scaling_mode_for") and int(Gfx.call("scaling_mode_for", "Android", "forward_plus", 0.85)) == Viewport.SCALING_3D_MODE_BILINEAR,
		"Android Forward+ avoids FSR compute upscale crash by using BILINEAR")
	_check(Gfx.has_method("ensure_renderer_for"),
		"Gfx exposes ensure_renderer_for() for persistent graphics API launch")
	if Gfx.has_method("ensure_renderer_for"):
		var relaunch: Dictionary = Gfx.call("ensure_renderer_for", "forward_plus", "", "mobile", 0, "Android", true)
		_check(str(relaunch.get("action", "")) == "restart" and Array(relaunch.get("args", [])).has("forward_plus"),
			"reopening app in mobile with stored preference=forward_plus relaunches into Forward+")
		var hold_ready: Dictionary = Gfx.call("ensure_renderer_for", "forward_plus", "forward_plus", "mobile", 1, "Android", true)
		_check(str(hold_ready.get("action", "")) == "restart",
			"already-proven Forward+ retries relaunch cleanly instead of falling back to Mobile")
	_check(Gfx.has_method("shadow_atlas_for") and int(Gfx.call("shadow_atlas_for", 2, "Android", false)) <= 2048,
		"Android shadow atlas caps at 2048 to avoid Mali VRAM/TDR loss")
	# 0.4.0: the probe is used on phones too. The old "BLIT_PASS fault" guess
	# predates the real crash cause (fragment subgroups, patch 0015); the
	# probe ran on the Mali-G715 in 0.3.1 with high-end effects on and in the
	# Godot 4.8 Forward+ build. It is captured once per change, not per frame.
	var prev_probe: bool = Gfx.reflection_probe
	Gfx.reflection_probe = true
	_check(Gfx.has_method("uses_reflection_probe_for") and bool(Gfx.call("uses_reflection_probe_for", "Android", false)),
		"Android Forward+ uses the studio reflection probe so objects reflect each other")
	Gfx.reflection_probe = false
	_check(not bool(Gfx.call("uses_reflection_probe_for", "Android", true)),
		"the reflection probe option still turns the probe off")
	Gfx.reflection_probe = prev_probe
	_check(Gfx.has_method("uses_debanding_for") and not bool(Gfx.call("uses_debanding_for", "Android", false)),
		"Android Forward+ skips viewport debanding pass unless risk is enabled")
	_check(Gfx.has_method("uses_occlusion_culling_for") and not bool(Gfx.call("uses_occlusion_culling_for", "Android", false)),
		"Android Forward+ skips occlusion culling pass unless risk is enabled")
	Gfx.gi_enabled = prev_gi
	Gfx.gi_mode = prev_gi_mode
	Gfx.scale_3d = prev_scale


# -------------------------------------------------------------------------
# Render session guard and Forward+ memory settings
# -------------------------------------------------------------------------

func _test_render_session_guard() -> void:
	print("GRAPHICS STEP: render session guard")
	var d: Dictionary = Gfx.resolve_render_session_boot("Android", "forward_plus", "", true)
	_check(not bool(d.get("crashed", true)), "no stored session is not a crash")
	_check(bool(d.get("risk_enabled", false)), "no stored session keeps the risk switch")

	d = Gfx.resolve_render_session_boot("Android", "forward_plus", "export", true)
	_check(bool(d.get("crashed", false)), "a stored export session marks the previous launch as crashed")
	_check(not bool(d.get("risk_enabled", true)), "a crash mid-export with high-end Forward+ on a phone turns it off")
	_check(str(d.get("reason", "")).contains("export"), "the revert names what was rendering")

	d = Gfx.resolve_render_session_boot("Android", "forward_plus", "live render", false)
	_check(bool(d.get("crashed", false)) and not bool(d.get("risk_enabled", true)) and str(d.get("reason", "x")) == "",
		"a crash without the high-end profile changes nothing and adds no warning")

	d = Gfx.resolve_render_session_boot("Android", "mobile", "export", true)
	_check(bool(d.get("risk_enabled", false)), "the Mobile renderer keeps the stored risk switch")
	d = Gfx.resolve_render_session_boot("Linux", "forward_plus", "export", true)
	_check(bool(d.get("risk_enabled", false)), "desktop keeps the stored risk switch")

	_reset_risk()
	Gfx.set_render_session("export")
	var raw: Variant = JSON.parse_string(FileAccess.get_file_as_string(Gfx.PATH))
	_check(raw is Dictionary and str((raw as Dictionary).get("render_session", "")) == "export",
		"a running export is persisted at once")
	Gfx.set_render_session("")
	raw = JSON.parse_string(FileAccess.get_file_as_string(Gfx.PATH))
	_check(raw is Dictionary and str((raw as Dictionary).get("render_session", "x")) == "",
		"a finished render clears the persisted session")

	var view_source := FileAccess.get_file_as_string("res://src/viewport/editor_view.gd")
	_check(view_source.count("_sync_render_session()") >= 7,
		"live render, the reusable probe, stills and camera captures all update the render session")
	_check(view_source.contains("NOTIFICATION_APPLICATION_PAUSED") and view_source.contains('Gfx.set_render_session("")'),
		"backgrounding the app never counts as a crash")
	_check(Gfx.describe_profile("test").contains("vram="), "the render profile log line reports GPU memory")


## Mali hung (device lost) in Forward+ GI light passes as soon as a spot
## light was in a live render: SDFGI (engine patch 0006) and, with "auto" GI on
## a phone, VoxelGI (engine patch 0007). Phones additionally keep spot/area
## lights out of whichever GI is active.
func _test_spot_gi_guard() -> void:
	print("GRAPHICS STEP: spot light GI guard")
	var prev_gi := Gfx.gi_enabled
	var prev_mode := Gfx.gi_mode
	var prev_risk := Gfx.risk_enabled
	Gfx.gi_enabled = true
	Gfx.risk_enabled = true
	Gfx.gi_mode = "sdfgi"
	_check(bool(Gfx.uses_sdfgi_for("Android", "forward_plus", "sdfgi")),
		"the fixture really runs SDFGI on Android Forward+ (risk on)")
	_check(not Gfx.spot_lights_feed_gi("Android", "forward_plus", "sdfgi", true, true),
		"Android Forward+ with SDFGI keeps spot lights out of GI")
	_check(not Gfx.spot_lights_feed_gi("iOS", "forward_plus", "sdfgi", true, true),
		"iOS Forward+ with SDFGI keeps spot lights out of GI")
	_check(Gfx.uses_voxel_gi_for("Android", "forward_plus", "auto", true, true)
			and not Gfx.uses_sdfgi_for("Android", "forward_plus", "auto"),
		"the crash setup: auto GI on Android Forward+ (risk on) runs VoxelGI, not SDFGI")
	_check(not Gfx.spot_lights_feed_gi("Android", "forward_plus", "auto", true, true)
			and not Gfx.spot_lights_feed_gi("Android", "forward_plus", "voxel", true, true),
		"Android Forward+ with VoxelGI keeps spot lights out of GI too")
	_check(Gfx.spot_lights_feed_gi("Linux", "forward_plus", "sdfgi", true, true)
			and Gfx.spot_lights_feed_gi("Linux", "forward_plus", "voxel", true, true),
		"desktop GI keeps spot light bounce")
	_check(Gfx.spot_lights_feed_gi("Android", "mobile", "auto", true, true)
			and Gfx.spot_lights_feed_gi("Android", "forward_plus", "auto", false, true)
			and Gfx.spot_lights_feed_gi("Android", "forward_plus", "voxel", true, false),
		"without any GI pass spot lights keep their normal bake mode")

	var doc = load("res://src/core/document.gd").new()
	add_child(doc)
	doc.new_project("Spot guard", "blank")
	var spot_id: String = doc.add_light("spot", Vector3(0.0, 3.0, 0.0))
	var area_id: String = doc.add_light("area", Vector3(1.0, 3.0, 0.0))
	var spot := (doc.nodes.get(spot_id) as Node3D).get_node_or_null("Light") as SpotLight3D
	var area := (doc.nodes.get(area_id) as Node3D).get_node_or_null("Light") as SpotLight3D
	for mode in ["sdfgi", "auto", "voxel"]:
		Gfx.gi_mode = mode
		doc.apply_graphics("Linux", "forward_plus")
		doc.apply_graphics("Android", "forward_plus")
		_check(spot != null and spot.light_bake_mode == Light3D.BAKE_DISABLED,
			"a spot light on Android Forward+ (GI %s) is excluded from GI (BAKE_DISABLED)" % mode)
		_check(area != null and area.light_bake_mode == Light3D.BAKE_DISABLED,
			"an area light (a SpotLight3D) is excluded too (GI %s)" % mode)
	_check(spot != null and spot.visible and spot.light_energy > 0.0,
		"the spot light still lights the scene directly")
	doc.apply_graphics("Linux", "forward_plus")
	_check(spot != null and spot.light_bake_mode == Light3D.BAKE_DYNAMIC,
		"desktop keeps the spot light in GI (BAKE_DYNAMIC)")
	doc.queue_free()
	Gfx.gi_enabled = prev_gi
	Gfx.gi_mode = prev_mode
	Gfx.risk_enabled = prev_risk


## Exact GPU breadcrumbs (engine patch 0008) are driven by a project setting
## the app writes; the crash log also gets the profile and the scene lights.
func _test_gpu_diagnostics() -> void:
	print("GRAPHICS STEP: GPU crash diagnostics")
	var prev := Gfx.gpu_diagnostics
	_check(Gfx.to_dict().has("gpu_diagnostics"), "GPU diagnostics is a saved graphics preference")
	Gfx.gpu_diagnostics = true
	Gfx.apply_globals()
	_check(bool(ProjectSettings.get_setting(Gfx.GPU_DIAGNOSTICS_SETTING, false)),
		"turning diagnostics on asks the engine for accurate breadcrumbs")
	_check(bool(ProjectSettings.get_setting(Gfx.GPU_TIMING_SETTING, false)),
		"turning diagnostics on asks the engine for per-pass GPU timing")
	_check(Gfx.describe_profile("test").contains("gpu_diag=true"), "the render profile log line reports diagnostics")
	_check(Gfx.describe_profile("test").contains(" ssil=") and Gfx.describe_profile("test").contains(" fog=")
			and Gfx.describe_profile("test").contains(" taa=") and Gfx.describe_profile("test").contains("reflection_probe="),
		"the render profile log line reports the high-end effects that are really on")
	Gfx.gpu_diagnostics = false
	Gfx.apply_globals()
	_check(not bool(ProjectSettings.get_setting(Gfx.GPU_DIAGNOSTICS_SETTING, true)),
		"turning diagnostics off releases accurate breadcrumbs")
	_check(not bool(ProjectSettings.get_setting(Gfx.GPU_TIMING_SETTING, true)),
		"turning diagnostics off stops per-pass GPU timing")
	Gfx.gpu_diagnostics = prev
	Gfx.apply_globals()
	var doc = load("res://src/core/document.gd").new()
	add_child(doc)
	doc.new_project("Light log", "blank")
	doc.add_light("spot", Vector3(0.0, 3.0, 0.0))
	var line: String = doc.describe_lights()
	_check(line.begins_with("Prodot lights [") and line.contains("spot(shadow=") and line.contains("angle="),
		"live render logs every light with its spot settings (%s)" % line)
	doc.queue_free()


func _test_isolation_switches() -> void:
	print("GRAPHICS STEP: Forward+ isolation switches")
	var saved := {
		"iso_depth_prepass": Gfx.iso_depth_prepass, "iso_pipeline_mode": Gfx.iso_pipeline_mode,
		"iso_fragment_subgroups": Gfx.iso_fragment_subgroups, "iso_refresh": Gfx.iso_refresh,
		"iso_fragment_subgroups_active": Gfx.iso_fragment_subgroups_active, "preset": Gfx.preset,
		"iso_cluster_mode": Gfx.iso_cluster_mode, "iso_cluster_guards": Gfx.iso_cluster_guards,
		"iso_cluster_mode_active": Gfx.iso_cluster_mode_active, "iso_cluster_guards_active": Gfx.iso_cluster_guards_active,
	}
	var boot_path := Gfx.ISO_BOOT_PATH
	var had_boot := FileAccess.file_exists(boot_path)
	var boot_text := FileAccess.get_file_as_string(boot_path) if had_boot else ""

	var fresh = GfxScript.new()
	_check(fresh.iso_depth_prepass and fresh.iso_pipeline_mode == "wait" and fresh.iso_fragment_subgroups == "auto" and fresh.iso_refresh == "settle"
			and fresh.iso_cluster_mode == "cpu" and fresh.iso_cluster_guards,
		"isolation switches default to the shipped behaviour (pre-pass on, wait for pipelines, subgroups auto, settle, CPU light clusters)")
	fresh.free()
	for key in ["iso_depth_prepass", "iso_pipeline_mode", "iso_fragment_subgroups", "iso_refresh", "iso_cluster_mode", "iso_cluster_guards"]:
		_check(Gfx.to_dict().has(key), "%s is a saved graphics preference" % key)

	Gfx.reset_isolation()
	_check(bool(ProjectSettings.get_setting(Gfx.ISO_DEPTH_PREPASS_SETTING, false)), "default: depth pre-pass enabled")
	_check(int(ProjectSettings.get_setting(Gfx.ISO_PIPELINE_SETTING, -9)) == 0, "default: engine waits for specialized pipelines")
	var preset_before: String = Gfx.preset
	Gfx.set_isolation("iso_depth_prepass", false)
	_check(not bool(ProjectSettings.get_setting(Gfx.ISO_DEPTH_PREPASS_SETTING, true)), "depth pre-pass off reaches the engine setting")
	_check(Gfx.preset == preset_before, "an isolation switch does not move the graphics preset to Custom")
	for mode in Gfx.ISO_PIPELINE_MODES.keys():
		Gfx.set_isolation("iso_pipeline_mode", mode)
		_check(int(ProjectSettings.get_setting(Gfx.ISO_PIPELINE_SETTING, -9)) == int(Gfx.ISO_PIPELINE_MODES[mode]),
			"pipelines=%s reaches debug/prodot/pipeline_mode" % mode)
	Gfx.set_isolation("iso_fragment_subgroups", "off")
	var cfg := ConfigFile.new()
	_check(cfg.load(boot_path) == OK and int(cfg.get_value("gpu", "fragment_subgroups", -1)) == 2
			and not cfg.has_section_key("gpu", "no_subgroups"),
		"subgroups off is written as fragment_subgroups=2, the key patch 0015 reads (no stale no_subgroups)")
	_check(str(Gfx.read_boot_state(boot_path)["fragment_subgroups"]) == "off", "the boot file reads back as subgroups off")
	Gfx.iso_fragment_subgroups_active = "on"
	_check(Gfx.isolation_summary().contains("subgroups=on (off after restart)"),
		"the summary says when a subgroup change waits for a restart (%s)" % Gfx.isolation_summary())
	Gfx.set_isolation("iso_refresh", "continuous")
	Gfx.iso_cluster_mode_active = "cpu"
	Gfx.iso_cluster_guards_active = true
	Gfx.set_isolation("iso_cluster_mode", "attachment")
	Gfx.set_isolation("iso_cluster_guards", false)
	cfg = ConfigFile.new()
	_check(cfg.load(boot_path) == OK and int(cfg.get_value("gpu", "cluster_mode", -1)) == 2 and bool(cfg.get_value("gpu", "no_cluster_guards", false))
			and not cfg.has_section_key("gpu", "cluster_pass"),
		"the cluster mode and its bounds checks are written under the keys patches 0013/0014 read (no stale cluster_pass)")
	var boot := Gfx.read_boot_state(boot_path)
	_check(str(boot["cluster_mode"]) == "attachment" and not bool(boot["cluster_guards"]), "the boot file reads back the cluster switches")
	_check(Gfx.restart_pending(), "a changed boot switch asks for a restart")
	_check(Gfx.isolation_summary().contains("cluster_mode=cpu (attachment after restart)") and Gfx.isolation_summary().contains("cluster_guards=on (off after restart)"),
		"the summary shows the running cluster pass and the one after restart (%s)" % Gfx.isolation_summary())
	Gfx.set_isolation("bogus_key", true)
	_check(not Gfx.isolation_default(), "changed switches are not the default")
	_check(Gfx.describe_profile("test").contains("iso[depth_prepass=off pipelines=uber"),
		"the render profile log line carries the isolation switches")
	var loaded = GfxScript.new()
	loaded.iso_pipeline_mode = "nonsense"
	loaded.iso_refresh = "nonsense"
	loaded.load_preferences()
	_check(loaded.iso_pipeline_mode == "uber" and loaded.iso_refresh == "continuous" and not loaded.iso_depth_prepass and loaded.iso_fragment_subgroups == "off"
			and loaded.iso_cluster_mode == "attachment" and not loaded.iso_cluster_guards,
		"isolation switches persist across a reload")
	loaded.free()
	var panel_pending = SettingsPanelScript.new()
	var pending_page := VBoxContainer.new()
	add_child(pending_page)
	panel_pending._isolation_section(pending_page)
	var pending_texts := []
	for node in pending_page.find_children("*", "Button", true, false):
		pending_texts.append((node as Button).text)
	_check("Restart now" in pending_texts, "the Diagnostics page offers a restart while a boot switch is pending")
	pending_page.queue_free()
	panel_pending.free()
	Gfx.reset_isolation()
	_check(str(Gfx.read_boot_state(boot_path)["fragment_subgroups"]) == "auto", "reset writes subgroups back to auto")
	boot = Gfx.read_boot_state(boot_path)
	_check(str(boot["cluster_mode"]) == "cpu" and bool(boot["cluster_guards"]),
		"reset writes the CPU light cluster build with bounds checks on")
	cfg = ConfigFile.new()
	_check(cfg.load(boot_path) == OK and int(cfg.get_value("gpu", "cluster_mode", -1)) == 3, "the CPU build is cluster_mode 3 in the boot file")
	# A boot file from 0.2.7-0.2.9 only has cluster_pass = 0: the engine
	# ignores it, so the app must report the engine default for the platform.
	var old_boot := ConfigFile.new()
	old_boot.set_value("gpu", "no_subgroups", false)
	old_boot.set_value("gpu", "cluster_pass", 0)
	var old_path := "user://prodot_boot_old_test.cfg"
	old_boot.save(old_path)
	_check(str(Gfx.read_boot_state(old_path)["cluster_mode"]) == Gfx.engine_cluster_default(),
		"an old boot file with only cluster_pass reads as the engine default")
	_check(str(Gfx.read_boot_state(old_path)["fragment_subgroups"]) == "auto",
		"an old boot file with no_subgroups=false reads as subgroups auto")
	DirAccess.remove_absolute(ProjectSettings.globalize_path(old_path))
	_check(Gfx.engine_cluster_default("Android") == "cpu" and Gfx.engine_cluster_default("Linux") == "msaa",
		"patch 0014 defaults to the CPU build on Android only")
	_check(not Gfx.subgroups_effective("auto", "Mali-G715 ARM") and not Gfx.subgroups_effective("auto", "PowerVR B-Series BXM-8-256 ImgTec")
			and Gfx.subgroups_effective("auto", "Adreno (TM) 740 Qualcomm") and Gfx.subgroups_effective("auto", "llvmpipe Unknown"),
		"subgroups auto is off on Mali and PowerVR, on elsewhere (same list as patch 0015)")
	_check(Gfx.subgroups_effective("on", "Mali-G715 ARM") and not Gfx.subgroups_effective("off", "Adreno (TM) 740 Qualcomm"),
		"subgroups on/off override the GPU check")
	var old_prefs = GfxScript.new()
	old_prefs.load_preferences()
	_check(old_prefs.iso_cluster_mode in Gfx.ISO_CLUSTER_MODES, "the saved cluster mode is always a known mode")
	old_prefs.free()
	Gfx.iso_fragment_subgroups_active = "auto"
	Gfx.iso_cluster_mode_active = "cpu"
	Gfx.iso_cluster_guards_active = true
	_check(Gfx.isolation_default() and not Gfx.restart_pending(), "reset restores every switch")

	var panel = SettingsPanelScript.new()
	var page := VBoxContainer.new()
	add_child(page)
	panel._isolation_section(page)
	var texts := []
	for node in page.find_children("*", "Label", true, false):
		texts.append((node as Label).text)
	for node in page.find_children("*", "Button", true, false):
		texts.append((node as Button).text)
	var joined := " | ".join(texts)
	for expected in ["FORWARD+ ISOLATION", "Depth pre-pass", "Pipelines", "Subgroup light loop", "Live render refresh", "Light cluster build", "Cluster bounds checks", "Run test scene (60 s)", "Reset switches"]:
		_check(joined.contains(expected), "the Diagnostics page shows '%s'" % expected)
	page.queue_free()
	panel.free()

	for key in saved.keys():
		Gfx.set(key, saved[key])
	Gfx.apply_globals()
	if had_boot:
		var restore := FileAccess.open(boot_path, FileAccess.WRITE)
		restore.store_string(boot_text)
		restore.close()
	else:
		DirAccess.remove_absolute(ProjectSettings.globalize_path(boot_path))


func _test_forward_plus_memory_settings() -> void:
	print("GRAPHICS STEP: Forward+ memory settings")
	var count := int(ProjectSettings.get_setting("rendering/reflections/reflection_atlas/reflection_count", 64))
	_check(count >= 1 and count <= 8,
		"the reflection atlas holds a few probes, not Godot's default 64 (one studio probe is used)")
	_check(not ProjectSettings.has_setting("rendering/rendering/anti_aliasing/quality/msaa_3d"),
		"project.godot has no misspelled rendering/rendering/ MSAA key")
	var view_src := FileAccess.get_file_as_string("res://src/viewport/editor_view.gd")
	_check(view_src.contains("\t_watch_pipeline_compiles(delta)"),
		"live render keeps re-rendering while pipelines compile (no single ubershader frame)")
	_check(view_src.count("await _warm_capture_pipelines(") >= 3,
		"stills, camera captures and sequence frames warm pipelines before the kept frame")
	_check(view_src.contains("\tif enabled and live_refresh_policy() == \"settle\":\n\t\t_start_pipeline_settle()"),
		"entering live render starts a pipeline settle window (default refresh policy)")
	var EditorViewScript = load("res://src/viewport/editor_view.gd")
	_check(int(EditorViewScript.pipeline_compilations_total()) >= 0, "pipeline compilation counters are readable")
