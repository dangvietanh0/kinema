extends Node
## Graphics and performance preferences.
##
## Every value here maps to a real Godot rendering API. Nothing is decorative:
## environment features go through Environment, viewport features through
## Viewport, shadow and scaling through RenderingServer. Options that the
## current renderer cannot honour are reported as unavailable and are never
## silently pretended to work.

signal changed

const PATH := "user://graphics.json"
## Bumped when the meaning of stored look values changes. 2 (0.4.0): the fog
## defaults moved to Godot's standard values; a file written before that keeps
## the old over-bright fog (anisotropy 0.68, sky affect 0.35) only if the user
## had changed them on purpose, which an older file cannot tell us, so those
## three values are reset once.
const LOOK_REVISION := 2
## Render layer 20 holds editor-only geometry (object markers, the transform
## gizmo). Reflection probes and GI never see it, so editing aids cannot be
## baked into reflections or bounce light (the "red reflection" bug).
const EDITOR_LAYER := 1 << 19
const SCENE_LAYERS := 0xFFFFF & ~EDITOR_LAYER
const STUDIO_SKY = preload("res://src/viewport/studio_sky.gdshader")

const PRESETS := {
	"performance": {
		"msaa": 0,
		"taa": false,
		"ssao": false,
		"ssil": false,
		"ssr": false,
		"glow": false,
		"gi_enabled": false,
		"volumetric_fog": false,
		"shadow_quality": 1,
		"shadow_distance": 28.0,
		"shadow_splits": 1,
		"scale_3d": 0.85,
	},
	"balanced": {
		"msaa": 1,
		"taa": false,
		"ssao": true,
		"ssil": false,
		"ssr": true,
		"glow": true,
		"gi_enabled": true,
		"volumetric_fog": false,
		"shadow_quality": 2,
		"shadow_distance": 40.0,
		"shadow_splits": 2,
		"scale_3d": 1.0,
	},
	"quality": {
		"msaa": 2,
		"taa": true,
		"ssao": true,
		"ssil": true,
		"ssr": true,
		"glow": true,
		"gi_enabled": true,
		"volumetric_fog": false,
		"shadow_quality": 3,
		"shadow_distance": 60.0,
		"shadow_splits": 4,
		"scale_3d": 1.0,
	},
}

var preset := "balanced"
var msaa := 1
var taa := false
var ssao := true
var ssao_quality := 2
var ssil := false
var ssr := true
var glow := true
var tonemap := 4
var exposure := 1.0
var shadow_quality := 2
var shadow_distance := 40.0
var shadow_splits := 2
var volumetric_fog := false
## Volumetric fog defaults follow Godot's Environment (anisotropy 0.2, sky
## affect 1.0). The density is lower than Godot's 0.05 because studio scenes
## are small and viewed from a few metres: 0.02 keeps light shafts readable
## without washing the subject out.
var volumetric_fog_density := 0.02
var volumetric_fog_anisotropy := 0.2
var volumetric_fog_sky_affect := 1.0
var depth_fog := false
var depth_fog_density := 0.006
var clouds_enabled := false
var cloud_coverage := 0.48
var cloud_density := 0.72
var cloud_speed := 0.025
var reflection_probe := true
var ssr_quality := 1
var gi_enabled := true
var gi_mode := "auto" # "auto" | "sdfgi" | "voxel"
var gi_energy := 1.0
var gi_bounce := 0.55
var gi_cascades := 4
var scale_3d := 1.0
var max_fps := 60
var gi_half_res := true
## Exact GPU crash breadcrumbs (engine patch 0008): a full GPU barrier before
## every command list, so a device-lost log names the list and shader that
## hung. Costs some GPU speed; on by default while the spot light hang is
## being tracked down.
const GPU_DIAGNOSTICS_SETTING := "debug/prodot/accurate_gpu_breadcrumbs"
## Engine patch 0009: per-pass GPU timestamps logged as "Prodot GPU frame".
const GPU_TIMING_SETTING := "debug/prodot/gpu_pass_timing"
var gpu_diagnostics := true
## Forward+ isolation switches (Settings > Diagnostics). Each one turns off or
## swaps one core Forward+ stage that still runs with every effect off, so a
## GPU hang on a phone can be pinned to a stage by flipping switches instead
## of rebuilding. Engine patch 0012 reads the pipeline mode at run time and
## the subgroup flag from user://prodot_boot.cfg when the renderer starts;
## patch 0013 reads the light cluster pass and its bounds checks from there too.
const ISO_PIPELINE_SETTING := "debug/prodot/pipeline_mode"
const ISO_DEPTH_PREPASS_SETTING := "rendering/driver/depth_prepass/enable"
const ISO_BOOT_PATH := "user://prodot_boot.cfg"
const ISO_PIPELINE_MODES := {"wait": 0, "godot": 1, "uber": 2}
const ISO_REFRESH_MODES := ["settle", "once", "continuous"]
## Light cluster build (patch 0014 reads "cluster_mode"): cpu = built on the
## CPU and uploaded, no light-volume draw or compute pass (the Forward+ crash
## fix, default); the others are Godot's GPU pass variants from patch 0013.
const ISO_CLUSTER_MODES := {"cpu": 3, "msaa": 0, "single": 1, "attachment": 2}
const ISO_CLUSTER_DEFAULT := "cpu"
const ISO_SUBGROUP_MODES := {"auto": 0, "on": 1, "off": 2}
var iso_depth_prepass := true
var iso_pipeline_mode := "wait"
## Subgroup ops in the Forward+ clustered light loops (patch 0015 reads
## "fragment_subgroups"): auto = off on Mali and PowerVR, where they fault the
## GPU, on elsewhere.
var iso_fragment_subgroups := "auto"
var iso_refresh := "settle"
var iso_cluster_mode := ISO_CLUSTER_DEFAULT
var iso_cluster_guards := true
## What the running renderer was started with (the boot file is read once).
var iso_fragment_subgroups_active := "auto"
var iso_cluster_mode_active := ISO_CLUSTER_DEFAULT
var iso_cluster_guards_active := true
var ssao_half_res := true
var shadow_16bit := false
var occlusion_culling := true
var lod_bias := 1.2
# Draft quality keeps the editor responsive while the camera, gizmo or
# playback is moving. It is a preference, not a preset value: turning it off
# should not mark the graphics preset as custom.
var draft_editing := true
## Last renderer the user asked for. Godot chooses the renderer when the
## process starts, so this is a request for the next launch, not a live switch.
var renderer_preference := ""
## A requested renderer that has not been confirmed by the running engine yet.
var renderer_pending := ""
var renderer_attempt_at := 0.0
var renderer_attempts := 0
## True only after a launch reached the editor with the requested backend. A
## pending switch that never gets here counts as a failed boot on the next
## launch; Android Forward+ falls back after one failure instead of retrying.
var renderer_ready := false
var last_renderer_error := ""
## Explicit opt-in to the full Forward+ feature set on Android/iOS. Enabling
## it writes a probe before the high-end profile applies; a launch that never
## reaches the editor reverts to the mobile-safe clamps on the next start.
var risk_enabled := false
var risk_boot := "idle"
var risk_last_error := ""
## The GPU work in flight ("live render", "export", "still"), persisted while it
## runs. Still set at the next launch means that launch died mid-render (on
## Android a GPU fault kills the process), see resolve_render_session_boot().
var render_session := ""
## What the previous launch was rendering when it stopped, for this launch only.
var last_render_crash := ""
## Legacy mirror for callers written before the preference split.
var renderer_choice := ""
var _restart_request := PackedStringArray()

const MSAA_MODES := [
	Viewport.MSAA_DISABLED,
	Viewport.MSAA_2X,
	Viewport.MSAA_4X,
	Viewport.MSAA_8X,
]
const SHADOW_ATLAS := [1024, 2048, 4096, 4096]
const TONEMAPS := [
	Environment.TONE_MAPPER_LINEAR,
	Environment.TONE_MAPPER_REINHARDT,
	Environment.TONE_MAPPER_FILMIC,
	Environment.TONE_MAPPER_ACES,
	Environment.TONE_MAPPER_AGX,
]

func _ready() -> void:
	load_preferences()
	# The renderer already started with the boot file of the previous launch.
	var boot := read_boot_state()
	iso_fragment_subgroups_active = str(boot["fragment_subgroups"])
	iso_cluster_mode_active = str(boot["cluster_mode"])
	iso_cluster_guards_active = bool(boot["cluster_guards"])
	write_boot_flags()
	Diag.set_context("isolation", isolation_summary())
	if not isolation_default():
		print("Prodot isolation: " + isolation_summary())
	# A preference written by an older build can name a renderer the platform
	# cannot serve (a stale Forward+ on Android, for instance). Repair it before
	# anything reads it so the process can never relaunch into a crashing
	# backend through a stored preference.
	var clean := sanitize_renderer_state(renderer_preference, renderer_pending, OS.get_name())
	if bool(clean.get("changed", false)):
		renderer_preference = str(clean.get("preference", renderer_preference))
		renderer_pending = str(clean.get("pending", ""))
		renderer_choice = renderer_preference
		save_preferences()
		last_renderer_error = str(clean.get("reason", ""))
	else:
		last_renderer_error = ""
	if renderer_preference == "":
		# An unset preference is not an error: adopt and persist the platform
		# default without writing a bogus "unsupported renderer" reason.
		renderer_preference = renderer_default_for_platform(OS.get_name())
		renderer_choice = renderer_preference
		save_preferences()
	renderer_choice = renderer_preference
	# Resolve the risk probe before any profile is applied. A stored "probing"
	# means the previous launch never reached the editor and must never apply
	# the high-end profile again.
	var risk_decision := begin_risk_boot(OS.get_name(), actual_method())
	risk_enabled = bool(risk_decision.get("risk_enabled", risk_enabled))
	risk_boot = str(risk_decision.get("boot", risk_boot))
	var risk_reason := str(risk_decision.get("reason", ""))
	if risk_reason != "":
		risk_last_error = risk_reason
	if str(risk_decision.get("action", "none")) != "none":
		save_preferences()
	var session_decision := resolve_render_session_boot(OS.get_name(), actual_method())
	if bool(session_decision.get("crashed", false)):
		last_render_crash = render_session
		risk_enabled = bool(session_decision.get("risk_enabled", risk_enabled))
		if str(session_decision.get("reason", "")) != "":
			risk_last_error = str(session_decision["reason"])
		if not risk_enabled:
			risk_boot = "idle"
		push_warning("Prodot: the previous launch stopped during %s; %s" % [last_render_crash, "high-end effects were turned off" if not risk_enabled else "render profile unchanged"])
		render_session = ""
		save_preferences()
	apply_globals()

# -------------------------------------------------------------------------
# Capability checks
# -------------------------------------------------------------------------

func renderer_name() -> String:
	return str(RenderingServer.get_current_rendering_method())

func display_name() -> String:
	match renderer_name():
		"forward_plus":
			return "Forward+ / Vulkan"
		"mobile":
			return "Mobile / Vulkan"
		"gl_compatibility":
			return "Compatibility / OpenGL"
	return renderer_name()

func is_forward() -> bool:
	return renderer_name() == "forward_plus"

func supports_environment_extras() -> bool:
	return is_forward()

# -------------------------------------------------------------------------
# Platform capability gate
# -------------------------------------------------------------------------
## The single source of truth for which renderers a platform may launch. The
## engine selects a rendering method at process start, so a request the platform
## cannot serve must never reach a restart: the choice is refused before any
## `--rendering-method` argument is built.

func supported_renderers(platform: String) -> Array[String]:
	var target := platform if platform != "" else OS.get_name()
	if target == "Android" or target == "iOS":
		# Forward+ is restored as an experimental mobile backend. The engine
		# still picks it at process start; the mobile-safe profile below keeps
		# its high-end features inside what a phone can sustain.
		return ["forward_plus", "mobile", "gl_compatibility"]
	return ["forward_plus", "mobile", "gl_compatibility"]


func is_renderer_supported(method: String, platform: String) -> bool:
	return supported_renderers(platform).has(method)


func renderer_unavailable_reason(method: String, platform: String) -> String:
	var resolved := platform if platform != "" else OS.get_name()
	if is_renderer_supported(method, resolved):
		return ""
	return "The %s renderer is not supported on this platform." % method


func renderer_entries(platform: String) -> Array:
	var resolved := platform if platform != "" else OS.get_name()
	var mobile := resolved == "Android" or resolved == "iOS"
	var entries: Array = []
	for value in ["forward_plus", "mobile", "gl_compatibility"]:
		var method := str(value)
		var experimental: bool = mobile and method == "forward_plus"
		var note := ""
		if experimental:
			note = "Experimental on %s: high-end Forward+ effects are clamped for stability." % resolved
		entries.append({
			"label": "Forward+ (Experimental)" if experimental else renderer_label(method),
			"value": method,
			"supported": is_renderer_supported(method, resolved),
			"reason": renderer_unavailable_reason(method, resolved),
			"experimental": experimental,
			"note": note,
		})
	return entries

# -------------------------------------------------------------------------
# Renderer selection
# -------------------------------------------------------------------------
## Godot selects a rendering method at process start. These helpers keep the
## request, the pending state and the running backend honest; nothing here
## pretends a live renderer switch is possible.

func actual_method() -> String:
	return renderer_name()


# -------------------------------------------------------------------------
# Renderer risk
# -------------------------------------------------------------------------
## High-end Forward+ effects are an explicit, persisted opt-in on Android/iOS.
## The probe only arms when the running backend is Forward+; enabling the
## switch under Mobile is allowed and takes effect the next time Forward+ runs.

func risk_supported(platform: String = OS.get_name()) -> bool:
	var resolved := platform if platform != "" else OS.get_name()
	return resolved == "Android" or resolved == "iOS"


func risk_active(platform: String = OS.get_name(), method: String = actual_method()) -> bool:
	return risk_enabled and risk_supported(platform) and method == "forward_plus"


## Pure boot decision. The caller applies the returned fields and saves only
## when the action is not "none". `preference` is the stored renderer request,
## unchanged by the risk decision.
func begin_risk_boot(platform: String, method: String) -> Dictionary:
	var resolved := platform if platform != "" else OS.get_name()
	var boot := "idle"
	var enabled := risk_enabled
	var action := "none"
	var reason := ""
	if risk_boot == "probing":
		if risk_enabled:
			action = "revert"
			enabled = false
			reason = "High-end Forward+ effects were reverted because the previous launch did not reach the editor."
		else:
			action = "clear"
	elif risk_enabled and risk_supported(resolved) and method == "forward_plus":
		action = "probe"
		boot = "probing"
	return {
		"action": action,
		"preference": renderer_preference,
		"boot": boot,
		"risk_enabled": enabled,
		"reason": reason,
	}


## Pure boot decision for a render session that never ended. A session left
## set means the previous launch was killed while the GPU was rendering (a
## device-lost GPU fault aborts the process). With the high-end profile on an
## Android/iOS Forward+ device that profile is turned off, the same way a
## failed risk probe is reverted; otherwise nothing changes.
func resolve_render_session_boot(platform: String, method: String, session: String = render_session, risk: bool = risk_enabled) -> Dictionary:
	if session == "":
		return {"crashed": false, "risk_enabled": risk, "reason": ""}
	var mobile := platform == "Android" or platform == "iOS"
	if risk and mobile and method == "forward_plus":
		return {
			"crashed": true,
			"risk_enabled": false,
			"reason": "High-end Forward+ effects were turned off because the previous %s stopped unexpectedly." % session,
		}
	return {"crashed": true, "risk_enabled": risk, "reason": ""}


## Mark GPU work as in flight ("live render", "export"; persisted at once) or
## finished (""). Repeated calls with the same value write nothing.
func set_render_session(kind: String) -> void:
	if render_session == kind:
		return
	Diag.event("gpu", ("begin " + kind) if kind != "" else ("end " + render_session))
	Diag.set_context("gpu_work", kind)
	render_session = kind
	save_preferences()


## Turn the high-end profile on. The probe is written before apply_all() so a
## crash during the first high-end frame is caught by the next launch.
func enable_risk(platform: String = OS.get_name(), method: String = actual_method()) -> bool:
	if not risk_supported(platform):
		return false
	risk_enabled = true
	risk_last_error = ""
	risk_boot = "probing" if risk_supported(platform) and method == "forward_plus" else "idle"
	save_preferences()
	if platform == OS.get_name() and method == actual_method():
		apply_all()
	return true


func disable_risk() -> void:
	risk_enabled = false
	risk_boot = "idle"
	save_preferences()
	apply_all()


func confirm_risk_probe() -> void:
	if risk_boot == "probing":
		risk_boot = "proven"
		save_preferences()


func renderer_default_for_platform(platform: String) -> String:
	return "mobile" if platform == "Android" or platform == "iOS" else "forward_plus"

func build_restart_args(preference: String, platform: String = OS.get_name()) -> PackedStringArray:
	var resolved := platform if platform != "" else OS.get_name()
	if preference == "auto" or preference == "" or not is_renderer_supported(preference, resolved):
		# Refuse before building: an unsupported backend never gets a restart arg.
		return PackedStringArray()
	var driver := "opengl3" if preference == "gl_compatibility" else "vulkan"
	return PackedStringArray(["--rendering-method", preference, "--rendering-driver", driver])

## Pure capability matrix. A method only claims a feature the engine can
## actually provide with that backend. Forward+ on Android/iOS keeps its look
## but runs a mobile-safe profile: high-end effects are clamped instead of
## pretending the phone can sustain them.
func capabilities_for(method: String, platform: String = OS.get_name(), risk: bool = false) -> Dictionary:
	var resolved := platform if platform != "" else OS.get_name()
	var mobile := resolved == "Android" or resolved == "iOS"
	var forward := method == "forward_plus"
	var compatibility := method == "gl_compatibility"
	var unlocked := forward and mobile and risk
	var caps := {
		"ssao": not compatibility,
		"ssao_quality": not compatibility,
		"ssil": forward and not mobile,
		"ssr": forward and not mobile,
		"taa": forward and not mobile,
		"volumetric_fog": forward and not mobile,
		"glow": true,
		"mobile_safe": mobile,
		"msaa_cap": 1 if mobile else 3,
		"scale_3d_cap": 0.85 if mobile else 1.0,
		"shadow_quality_cap": 2 if mobile else 3,
		"max_fps_cap": 60 if mobile else 0,
	}
	if unlocked:
		caps["ssil"] = true
		caps["ssr"] = true
		caps["taa"] = true
		caps["volumetric_fog"] = true
		caps["msaa_cap"] = 3
		caps["scale_3d_cap"] = 1.0
		caps["shadow_quality_cap"] = 3
		caps["max_fps_cap"] = 120
	caps["risk_unlocked"] = unlocked
	caps["risk_reason"] = "High-end effects are on. Stability is not guaranteed." if unlocked else ""
	return caps

## Pure effective profile. Desktop and the Mobile backend keep the stored
## values. Android/iOS Forward+ runs the wave-2 clamps unless the explicit risk
## switch is on, in which case only the engine's hard maxima apply.
func risk_profile(platform: String, method: String, enabled: bool) -> Dictionary:
	var resolved := platform if platform != "" else OS.get_name()
	var profile := {
		"msaa": msaa,
		"taa": taa,
		"ssao": ssao,
		"ssil": ssil,
		"ssr": ssr,
		"glow": glow,
		"volumetric_fog": volumetric_fog,
		"shadow_quality": shadow_quality,
		"shadow_distance": shadow_distance,
		"shadow_splits": shadow_splits,
		"scale_3d": scale_3d,
		"max_fps": max_fps,
	}
	if method != "forward_plus" or (resolved != "Android" and resolved != "iOS"):
		return profile
	if not enabled:
		profile["taa"] = false
		profile["ssil"] = false
		profile["ssr"] = false
		profile["volumetric_fog"] = false
		profile["msaa"] = mini(int(profile["msaa"]), 1)
		profile["scale_3d"] = minf(float(profile["scale_3d"]), 0.85)
		profile["shadow_quality"] = mini(int(profile["shadow_quality"]), 2)
		profile["shadow_distance"] = minf(float(profile["shadow_distance"]), 40.0)
		profile["shadow_splits"] = mini(int(profile["shadow_splits"]), 2)
		profile["max_fps"] = clampi(int(profile["max_fps"]), 1, 60)
		return profile
	# Risk on: the same hard maxima a desktop build can serve. The switch
	# removes the mobile clamp; it never invents values the engine cannot run.
	profile["msaa"] = mini(int(profile["msaa"]), 3)
	profile["scale_3d"] = minf(float(profile["scale_3d"]), 1.0)
	profile["shadow_quality"] = mini(int(profile["shadow_quality"]), 3)
	profile["shadow_distance"] = minf(float(profile["shadow_distance"]), 100.0)
	profile["shadow_splits"] = mini(int(profile["shadow_splits"]), 4)
	profile["max_fps"] = clampi(int(profile["max_fps"]), 1, 120)
	return profile


## The effective values for the running backend, including the live risk
## switch. On Android/iOS Forward+ with risk off the stored preference may stay
## high, but every applied value is clamped so a desktop-quality preset cannot
## disable the phone in one launch.
func safe_forward_plus_profile(platform: String = OS.get_name(), actual_method: String = renderer_name(), risk: bool = risk_enabled) -> Dictionary:
	return risk_profile(platform, actual_method, risk)

func sanitize_renderer_state(preference: String, pending: String, platform: String) -> Dictionary:
	var resolved := platform if platform != "" else OS.get_name()
	var default_method := renderer_default_for_platform(resolved)
	var safe_preference := preference
	var safe_pending := pending
	var changed := false
	var reason := ""
	if safe_preference == "":
		# An empty preference is unset, not unsupported: adopt the platform
		# default silently so first run never shows a bogus error.
		safe_preference = default_method
	elif not is_renderer_supported(safe_preference, resolved):
		safe_preference = default_method
		changed = true
		reason = "Unsupported renderer '%s' on %s. The platform default '%s' is being used." % [str(preference), resolved, default_method]
	if pending != "" and not is_renderer_supported(pending, resolved):
		safe_pending = ""
		changed = true
		if reason == "":
			reason = "Pending renderer '%s' on %s is unsupported and was cleared. The platform default '%s' is being used." % [str(pending), resolved, default_method]
	return {
		"preference": safe_preference,
		"pending": safe_pending,
		"changed": changed,
		"reason": reason,
	}


func prepare_renderer_switch(preference: String, platform: String = OS.get_name()) -> Dictionary:
	var resolved := platform if platform != "" else OS.get_name()
	var usable := preference == "auto" or is_renderer_supported(preference, resolved)
	if not usable:
		# M1: refuse before anything is stored. A blocked switch leaves every
		# stored field exactly as it was and never writes the preference file.
		return {
			"restart_required": false,
			"blocked": true,
			"reason": renderer_unavailable_reason(preference, resolved),
			"preference": renderer_preference,
			"args": PackedStringArray(),
		}
	var target := preference if preference != "auto" else renderer_default_for_platform(resolved)
	renderer_preference = target
	renderer_choice = target
	renderer_pending = ""
	renderer_attempts = 0
	renderer_attempt_at = 0.0
	# A simulated platform (tests) cannot be compared with the live backend:
	# the same method on another platform is still a real restart request.
	if target == actual_method() and resolved == OS.get_name():
		_restart_request = PackedStringArray()
		save_preferences()
		return {
			"restart_required": false,
			"blocked": false,
			"preference": target,
			"args": PackedStringArray(),
			"actual": actual_method(),
		}
	renderer_pending = target
	renderer_attempt_at = Time.get_unix_time_from_system()
	# The next launch has not proven this backend yet. If the editor never
	# appears, the one-failed-boot rule catches it on the following launch.
	renderer_ready = false
	var args := build_restart_args(target, resolved)
	_restart_request = args
	save_preferences()
	return {
		"restart_required": true,
		"blocked": false,
		"preference": target,
		"args": args,
		"actual": actual_method(),
	}

## Pure startup resolution. A request is retried at most twice; after that the
## platform default wins and the UI reports why. `attempts` is the number of
## restarts already issued for this pending request. `ready` is false when the
## previous launch never reached the editor; Android/iOS Forward+ falls back
## after that single failure instead of being retried into.
func resolve_startup_renderer(preference: String, pending: String, actual: String,
		attempts: int, platform: String, ready: bool = true) -> Dictionary:
	var resolved := platform if platform != "" else OS.get_name()
	var fallback := renderer_default_for_platform(resolved)
	var mobile := resolved == "Android" or resolved == "iOS"
	if pending == "forward_plus" and mobile and not ready and pending != actual:
		# One failed Android/iOS Forward+ boot is enough. Do not retry into a
		# backend that did not reach the editor.
		return {
			"action": "fallback",
			"preference": fallback,
			"pending": "",
			"args": build_restart_args(fallback, resolved) if fallback != actual else PackedStringArray(),
			"reason": "Forward+ did not reach the editor on the previous launch. The platform default renderer is active.",
		}
	if pending != "" and not is_renderer_supported(pending, resolved):
		# A stale or unsupported pending is never retried into: fall back to the
		# platform default immediately, with restart args only if that default
		# differs from the backend that is actually running.
		return {
			"action": "fallback",
			"preference": fallback,
			"pending": "",
			"args": build_restart_args(fallback, resolved) if fallback != actual else PackedStringArray(),
			"reason": "Pending renderer '%s' is unsupported on %s. The platform default is active." % [pending, resolved],
		}
	var clean := sanitize_renderer_state(preference, pending, resolved)
	var safe_preference: String = str(clean.get("preference", preference))
	var safe_pending: String = str(clean.get("pending", ""))
	if safe_pending == "":
		return {"action": "none", "preference": safe_preference, "pending": "", "args": PackedStringArray(), "reason": ""}
	if safe_pending == actual:
		# The requested backend is running, but it is not proven until the
		# editor's 3D viewport has drawn. Keep the request so a crash before
		# that frame still counts as the one failed attempt next launch.
		return {"action": "none", "preference": safe_preference, "pending": safe_pending, "args": PackedStringArray(), "reason": ""}
	if attempts < 2:
		return {
			"action": "restart",
			"preference": safe_pending,
			"pending": safe_pending,
			"args": build_restart_args(safe_pending, resolved),
			"reason": "",
		}
	return {
		"action": "fallback",
		"preference": fallback,
		"pending": "",
		"args": build_restart_args(fallback, resolved) if fallback != actual else PackedStringArray(),
		"reason": "The selected renderer was not accepted after two restarts. The platform default renderer is active.",
	}

func ensure_renderer_for(pref: String, pending: String, actual: String, attempts: int, platform: String, ready: bool) -> Dictionary:
	var resolved := platform if platform != "" else OS.get_name()
	if pending == "":
		if pref != "" and pref != actual and is_renderer_supported(pref, resolved):
			return {
				"action": "restart",
				"preference": pref,
				"pending": pref,
				"args": build_restart_args(pref, resolved),
				"reason": "",
			}
		return {"action": "none", "preference": pref, "pending": "", "args": PackedStringArray(), "reason": ""}
	return resolve_startup_renderer(pref, pending, actual, attempts, resolved, ready)


func ensure_renderer() -> Dictionary:
	if renderer_pending == "":
		var relaunch := ensure_renderer_for(renderer_preference, "", actual_method(), renderer_attempts, OS.get_name(), renderer_ready)
		if str(relaunch.get("action", "none")) == "restart":
			renderer_pending = str(relaunch.get("pending", renderer_preference))
			renderer_attempts = 1
			renderer_attempt_at = Time.get_unix_time_from_system()
			# Keep renderer_ready if this backend was already proven on an
			# earlier launch; only prepare_renderer_switch() marks an unproven switch.
			_restart_request = relaunch.get("args", PackedStringArray())
			last_renderer_error = ""
			save_preferences()
		return relaunch
	var request := renderer_pending
	var now := Time.get_unix_time_from_system()
	# A stale pending request is not retried forever. If the first attempt is
	# older than the verification window, treat it as failed.
	if renderer_attempt_at > 0.0 and now - renderer_attempt_at > 60.0:
		renderer_attempts = 2
	var result := ensure_renderer_for(
		renderer_preference, renderer_pending, actual_method(), renderer_attempts,
		OS.get_name(), renderer_ready
	)
	match str(result.get("action", "none")):
		"none":
			if renderer_pending != "" and not renderer_ready \
					and renderer_pending == actual_method():
				# The requested backend is running but the editor has not drawn
				# its first 3D frame yet. Keep the pending request and the
				# attempt bookkeeping; mark_renderer_ready() clears them after
				# that frame, and a crash before it fails over next launch.
				_restart_request = PackedStringArray()
				last_renderer_error = ""
			else:
				renderer_pending = ""
				renderer_attempts = 0
				renderer_attempt_at = 0.0
				_restart_request = PackedStringArray()
				last_renderer_error = ""
		"restart":
			renderer_attempts += 1
			renderer_attempt_at = now
			_restart_request = result.get("args", PackedStringArray())
			last_renderer_error = ""
		"fallback":
			renderer_preference = str(result.get("preference", renderer_default_for_platform(OS.get_name())))
			renderer_choice = renderer_preference
			renderer_pending = ""
			renderer_attempts = 0
			renderer_attempt_at = 0.0
			_restart_request = PackedStringArray()
			if request == "forward_plus":
				last_renderer_error = "Forward+ did not reach the editor on the previous launch. The platform default renderer is active."
			else:
				last_renderer_error = "The selected renderer was not accepted after two restarts. The platform default is active."
	save_preferences()
	return result

## Called by the shell once startup resolution is done and this launch reached
## the editor. Never called before resolution and never on the restart path.
func mark_renderer_ready() -> void:
	renderer_ready = true
	if risk_boot == "probing":
		risk_boot = "proven"
	if renderer_pending != "" and renderer_pending == actual_method():
		renderer_pending = ""
		renderer_attempts = 0
		renderer_attempt_at = 0.0
		_restart_request = PackedStringArray()
	save_preferences()

## The renderer the project actually requests for this feature set. Both
## renderer surfaces use this so the mobile override is never ignored.
func project_renderer_request(features := PackedStringArray()) -> String:
	var setting := "rendering/renderer/rendering_method"
	if features.is_empty():
		return str(ProjectSettings.get_setting_with_override(setting))
	return str(ProjectSettings.get_setting_with_override_and_custom_features(setting, features))

func consume_restart_request() -> PackedStringArray:
	var args := _restart_request
	_restart_request = PackedStringArray()
	return args

# -------------------------------------------------------------------------
# Apply
# -------------------------------------------------------------------------

func shadow_atlas_for(quality: int, platform: String = OS.get_name(), risk: bool = risk_enabled) -> int:
	var idx := clampi(quality, 0, 3)
	var mobile := platform == "Android" or platform == "iOS"
	if mobile and not risk:
		return [1024, 1024, 2048, 2048][idx]
	return SHADOW_ATLAS[idx]


## The studio reflection probe is captured once per scene change (UPDATE_ONCE),
## so its cost is a few cube-face renders after an edit, not per frame. Since
## 0.4.0 it is used on phones too: without it nothing but the sky is reflected
## off screen, and objects never appear in each other's reflections. The
## platform and risk arguments stay for callers and tests.
func uses_reflection_probe_for(_platform: String = OS.get_name(), _risk: bool = risk_enabled) -> bool:
	return reflection_probe


func uses_debanding_for(platform: String = OS.get_name(), risk: bool = risk_enabled) -> bool:
	var mobile := platform == "Android" or platform == "iOS"
	if mobile and not risk:
		return false
	return true


func uses_occlusion_culling_for(platform: String = OS.get_name(), risk: bool = risk_enabled) -> bool:
	var mobile := platform == "Android" or platform == "iOS"
	if mobile and not risk:
		return false
	return occlusion_culling


func apply_globals() -> void:
	var profile := safe_forward_plus_profile()
	var quality := int(profile["shadow_quality"])
	Engine.max_fps = int(profile["max_fps"])
	if gi_enabled:
		RenderingServer.gi_set_use_half_resolution(gi_half_res)
	ProjectSettings.set_setting(GPU_DIAGNOSTICS_SETTING, gpu_diagnostics)
	ProjectSettings.set_setting(GPU_TIMING_SETTING, gpu_diagnostics)
	ProjectSettings.set_setting(ISO_DEPTH_PREPASS_SETTING, iso_depth_prepass)
	ProjectSettings.set_setting(ISO_PIPELINE_SETTING, int(ISO_PIPELINE_MODES.get(iso_pipeline_mode, 0)))
	RenderingServer.directional_soft_shadow_filter_set_quality(quality)
	RenderingServer.positional_soft_shadow_filter_set_quality(quality)
	RenderingServer.directional_shadow_atlas_set_size(shadow_atlas_for(quality), shadow_16bit)

func uses_sdfgi_for(platform: String = OS.get_name(), method: String = renderer_name(), mode: String = gi_mode) -> bool:
	if method != "forward_plus":
		return false
	if mode == "voxel":
		return false
	var mobile := platform == "Android" or platform == "iOS"
	# On Android/iOS Forward+, "auto" routes GI through VoxelGI to avoid Mali
	# Vulkan SDFGI 3D clipmap compute crashes when the camera moves/orbits. An
	# explicit "sdfgi" choice is honoured only with the high-end risk switch on,
	# so a stored preference can never put a phone back on that crash path.
	if mobile and (mode != "sdfgi" or not risk_enabled):
		return false
	return true


## Whether spot (and area) lights may feed Forward+ GI (SDFGI or VoxelGI).
## A spot light in a live Forward+ render hung Mali GPUs (device lost) in the
## GI light passes: first SDFGI's `sdfgi_direct_light` (a `continue` inside a
## `switch`, engine patch 0006), then, with "auto" GI on a phone routing
## through VoxelGI, in the frame's compute work before the first shadow pass
## (engine patch 0007 bounds the VoxelGI light march and the light-cluster
## loop). As a second guard, Android/iOS Forward+ keeps spot/area lights out of
## whichever GI is active (`BAKE_DISABLED` removes a light from both SDFGI and
## VoxelGI). They still light and shadow the scene directly; only their
## indirect bounce is dropped.
func spot_lights_feed_gi(platform: String = OS.get_name(), method: String = renderer_name(),
		mode: String = gi_mode, enabled: bool = gi_enabled, risk: bool = risk_enabled) -> bool:
	if not enabled:
		return true
	var sdfgi := uses_sdfgi_for(platform, method, mode)
	var voxel := uses_voxel_gi_for(platform, method, mode, risk, enabled)
	if not sdfgi and not voxel:
		return true
	return platform != "Android" and platform != "iOS"


## VoxelGI is a Forward+ feature (the Mobile renderer ignores it). On Android
## and iOS it stays off unless the explicit high-end switch is on: Godot
## 4.7.2 resolves VoxelGI through a compute pass that binds its R8G8_UINT
## buffer with a linear sampler (invalid Vulkan, faults Mali GPUs; patched in
## scripts/godot-patches), and the per-frame 3D-texture light update plus the
## baked octree are the largest GPU allocations the editor can make on a
## phone. The same rule keeps the "auto" mode honest on every platform.
func uses_voxel_gi_for(platform: String = OS.get_name(), method: String = renderer_name(),
		mode: String = gi_mode, risk: bool = risk_enabled, enabled: bool = gi_enabled) -> bool:
	if not enabled or method != "forward_plus":
		return false
	var mobile := platform == "Android" or platform == "iOS"
	if mobile and not risk:
		return false
	return not uses_sdfgi_for(platform, method, mode)


func scaling_mode_for(platform: String = OS.get_name(), method: String = renderer_name(), scale: float = 1.0) -> Viewport.Scaling3DMode:
	var mobile := platform == "Android" or platform == "iOS"
	if mobile:
		return Viewport.SCALING_3D_MODE_BILINEAR
	return Viewport.SCALING_3D_MODE_FSR if (scale < 0.999 and method == "forward_plus") else Viewport.SCALING_3D_MODE_BILINEAR


## The only safe way to turn an MSAA preference index (0 off, 1 2x, 2 4x, 3 8x)
## into a Viewport mode. Vulkan only guarantees 1x and 4x framebuffer samples;
## 2x and 8x are optional and Mali GPUs expose exactly 1x|4x. Godot's Vulkan
## driver silently creates an unsupported 2x target as a 1-sample image while
## Forward+ still records its MSAA resolve (vkCmdResolveImage) and runs the
## sampler2DMS resolve compute passes on it. That is invalid Vulkan and faults
## Mali GPUs (VK_ERROR_DEVICE_LOST) in live render and every export. On
## Android/iOS Vulkan backends, 2x therefore never reaches the driver. Mobile
## renderer: the interactive viewport falls back to no MSAA (callers add FXAA)
## and offline captures use the guaranteed 4x; 8x clamps to 4x. Forward+ on
## Android/iOS never allocates MSAA targets at all (FXAA everywhere).
func msaa_mode_for(index: int, purpose: String = "view", platform: String = OS.get_name(),
		method: String = renderer_name()) -> Viewport.MSAA:
	var idx := clampi(index, 0, MSAA_MODES.size() - 1)
	if idx == 0:
		return Viewport.MSAA_DISABLED
	var resolved := platform if platform != "" else OS.get_name()
	var mobile := resolved == "Android" or resolved == "iOS"
	var vulkan := method == "forward_plus" or method == "mobile"
	if mobile and method == "forward_plus":
		# Forward+ has no on-tile MSAA path: every sample of colour, depth,
		# normal/roughness (and the VoxelGI buffer) lives in memory and is
		# resolved by compute passes. At export sizes that is hundreds of MB of
		# unified memory on a phone, the trigger for Mali GPU faults under
		# memory pressure. Captures use FXAA instead (see uses_fxaa_for()).
		return Viewport.MSAA_DISABLED
	if mobile and vulkan:
		if idx == 1:
			return Viewport.MSAA_4X if purpose == "capture" else Viewport.MSAA_DISABLED
		return Viewport.MSAA_4X
	return MSAA_MODES[idx]


## Honest UI label for an MSAA preference index on the running backend: the
## sample count the viewport really gets, or FXAA when no MSAA target is used.
func msaa_label(index: int, platform: String = OS.get_name(), method: String = renderer_name()) -> String:
	if clampi(index, 0, MSAA_MODES.size() - 1) == 0:
		return "Off"
	match msaa_mode_for(index, "view", platform, method):
		Viewport.MSAA_2X:
			return "2×"
		Viewport.MSAA_4X:
			return "4×"
		Viewport.MSAA_8X:
			return "8×"
	return "FXAA"


## True when an MSAA request could not be honoured with real samples, so the
## viewport must fall back to FXAA to keep edges anti-aliased.
func uses_fxaa_for(index: int, purpose: String = "view", platform: String = OS.get_name(),
		method: String = renderer_name()) -> bool:
	return clampi(index, 0, MSAA_MODES.size() - 1) > 0 \
		and msaa_mode_for(index, purpose, platform, method) == Viewport.MSAA_DISABLED


func apply_viewport(viewport: Viewport) -> void:
	if viewport == null:
		return
	var profile := safe_forward_plus_profile()
	var quality := clampi(int(profile["shadow_quality"]), 0, 3)
	var scale := clampf(float(profile["scale_3d"]), 0.5, 1.0)
	var msaa_idx := clampi(int(profile["msaa"]), 0, 3)
	viewport.use_occlusion_culling = uses_occlusion_culling_for(OS.get_name(), risk_enabled)
	viewport.use_debanding = uses_debanding_for(OS.get_name(), risk_enabled)
	var msaa_mode := msaa_mode_for(msaa_idx, "view")
	viewport.msaa_3d = msaa_mode
	# FXAA covers the edges whenever no real MSAA target is used, including
	# a 2x request that msaa_mode_for() could not honour on this GPU.
	viewport.screen_space_aa = Viewport.SCREEN_SPACE_AA_FXAA if (uses_fxaa_for(msaa_idx, "view") or (msaa_mode == Viewport.MSAA_DISABLED and preset != "performance")) else Viewport.SCREEN_SPACE_AA_DISABLED
	viewport.scaling_3d_scale = scale
	viewport.scaling_3d_mode = scaling_mode_for(OS.get_name(), renderer_name(), scale)
	viewport.use_taa = bool(profile["taa"]) and is_forward()
	viewport.positional_shadow_atlas_size = shadow_atlas_for(quality)
	var base_lod := 1.4 if quality <= 1 else (0.85 if quality == 2 else 0.4)
	viewport.mesh_lod_threshold = base_lod * clampf(lod_bias, 0.5, 2.5)

func apply_environment(env: Environment) -> void:
	if env == null:
		return
	var method := renderer_name()
	var forward := method == "forward_plus"
	var vulkan := forward or method == "mobile"
	var mobile_platform := OS.get_name() == "Android" or OS.get_name() == "iOS"
	var profile := safe_forward_plus_profile()
	env.tonemap_mode = TONEMAPS[clampi(tonemap, 0, TONEMAPS.size() - 1)]
	env.tonemap_exposure = exposure
	# Ambient and reflected light are not set here: they belong to the world
	# (sky, HDRI or dark), see EditorView.apply_world_lighting(). The world's
	# background is the only source, as in a stock Godot scene, so what is seen
	# behind the scene is exactly what lights and reflects in it.
	var sdfgi_active := gi_enabled and uses_sdfgi_for(OS.get_name(), method, gi_mode)
	env.ssao_enabled = bool(profile["ssao"]) and forward
	# SSAO quality is not an Environment property: in Godot 4.7 it lives on
	# RenderingServer as a global quality override (very low..ultra).
	if forward:
		var q_lvl := mini(ssao_quality + 1, 2) if (mobile_platform and not risk_enabled) else clampi(ssao_quality + 1, 1, 4)
		RenderingServer.environment_set_ssao_quality(
			q_lvl, ssao_half_res, 1.0, 2, 0.0, 0.0
		)
	env.ssil_enabled = bool(profile["ssil"]) and forward
	env.ssil_radius = 4.5
	env.ssil_intensity = 1.15
	env.sdfgi_enabled = sdfgi_active
	env.sdfgi_use_occlusion = true
	env.sdfgi_read_sky_light = true
	env.sdfgi_bounce_feedback = clampf(gi_bounce, 0.0, 1.5)
	env.sdfgi_cascades = mini(gi_cascades, 2 if not risk_enabled else 3) if mobile_platform else clampi(gi_cascades, 1, 6)
	env.sdfgi_min_cell_size = (0.35 if not risk_enabled else 0.30) if mobile_platform else 0.22
	env.sdfgi_y_scale = Environment.SDFGI_Y_SCALE_75_PERCENT
	env.sdfgi_energy = clampf(gi_energy, 0.0, 3.0)
	env.sdfgi_normal_bias = 1.1
	env.sdfgi_probe_bias = 1.1
	# Screen-space reflections with Godot's own fade and depth tolerance. The
	# quality setting only changes the ray march length (64 is Godot's default).
	env.ssr_enabled = bool(profile["ssr"]) and forward
	env.ssr_max_steps = [32, 64, 128][clampi(ssr_quality, 0, 2)]
	env.ssr_fade_in = 0.15
	env.ssr_fade_out = 2.0
	env.ssr_depth_tolerance = 0.5
	env.glow_enabled = bool(profile["glow"])
	# Volumetric fog: Godot's standard scattering model. Albedo is white and the
	# phase anisotropy moderate, so a lit volume does not flare to white when
	# the camera looks toward a light. Only shadowed lights carve shafts; a
	# light without shadows lights the fog on both sides of an object, which is
	# why new lights cast shadows by default.
	env.volumetric_fog_enabled = bool(profile["volumetric_fog"]) and forward
	env.volumetric_fog_density = clampf(volumetric_fog_density, 0.001, 0.15)
	env.volumetric_fog_albedo = Color(1.0, 1.0, 1.0)
	env.volumetric_fog_emission = Color(0.0, 0.0, 0.0)
	env.volumetric_fog_anisotropy = clampf(volumetric_fog_anisotropy, -0.9, 0.9)
	env.volumetric_fog_sky_affect = clampf(volumetric_fog_sky_affect, 0.0, 1.0)
	env.volumetric_fog_length = 64.0
	env.volumetric_fog_detail_spread = 2.0
	env.volumetric_fog_gi_inject = 1.0
	env.volumetric_fog_ambient_inject = 0.0
	env.volumetric_fog_temporal_reprojection_enabled = true
	env.volumetric_fog_temporal_reprojection_amount = 0.9
	env.fog_enabled = depth_fog
	env.fog_density = clampf(depth_fog_density, 0.0005, 0.08)
	# Depth fog takes its colour from the background, so it is black in a dark
	# world and sky-tinted under a sky; it never adds light of its own.
	env.fog_aerial_perspective = 1.0
	env.fog_sky_affect = 1.0
	if env.sky != null and env.sky.sky_material is ShaderMaterial:
		var mat := env.sky.sky_material as ShaderMaterial
		mat.set_shader_parameter("clouds_enabled", clouds_enabled)
		mat.set_shader_parameter("cloud_coverage", clampf(cloud_coverage, 0.0, 1.0))
		mat.set_shader_parameter("cloud_density", clampf(cloud_density, 0.0, 2.0))
		mat.set_shader_parameter("cloud_speed", clampf(cloud_speed, 0.0, 0.2))

## One-line summary of what the renderer is really asked to do, written to the
## device log when live render or an export starts. A crash report (logcat)
## then shows the exact effective profile instead of the stored preferences.
func describe_profile(context: String, viewport: Viewport = null) -> String:
	var profile := safe_forward_plus_profile()
	var parts := PackedStringArray([
		"Prodot render [%s]" % context,
		"method=%s" % renderer_name(),
		"gpu=%s" % RenderingServer.get_video_adapter_name(),
		"risk=%s" % str(risk_enabled),
		"shadow_q=%d" % int(profile["shadow_quality"]),
		"ssao=%s" % str(bool(profile["ssao"])),
		"ssil=%s ssr=%s taa=%s fog=%s" % [str(bool(profile["ssil"])), str(bool(profile["ssr"])), str(bool(profile["taa"])), str(bool(profile["volumetric_fog"]))],
		"reflection_probe=%s depth_fog=%s" % [str(reflection_probe), str(depth_fog)],
		"glow=%s" % str(bool(profile["glow"])),
		"gi=%s voxel=%s sdfgi=%s" % [str(gi_enabled), str(uses_voxel_gi_for()), str(gi_enabled and uses_sdfgi_for())],
		"clouds=%s" % str(clouds_enabled),
		"gpu_diag=%s" % str(gpu_diagnostics),
		"iso[%s]" % isolation_summary(),
		"vram=%.0fMB" % (RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_VIDEO_MEM_USED) / 1048576.0),
	])
	if viewport != null:
		parts.append("size=%dx%d msaa=%d fxaa=%s scale=%.2f atlas=%d" % [
			viewport.size.x if viewport is SubViewport else 0,
			viewport.size.y if viewport is SubViewport else 0,
			int(viewport.msaa_3d),
			str(viewport.screen_space_aa == Viewport.SCREEN_SPACE_AA_FXAA),
			viewport.scaling_3d_scale,
			viewport.positional_shadow_atlas_size,
		])
	return " ".join(parts)


func apply_all() -> void:
	apply_globals()
	for view in get_tree().get_nodes_in_group("kinema_viewport"):
		if view is SubViewport:
			apply_viewport(view)
	for env_node in get_tree().get_nodes_in_group("kinema_environment"):
		if env_node is WorldEnvironment and env_node.environment != null:
			apply_environment(env_node.environment)
	changed.emit()

func apply_preset(name: String) -> void:
	if not PRESETS.has(name):
		return
	preset = name
	var values: Dictionary = PRESETS[name]
	for key in values.keys():
		set(key, values[key])
	if name == "quality":
		ssao_quality = 3
	elif name == "balanced":
		ssao_quality = 2
	else:
		ssao_quality = 1
	save_preferences()
	apply_all()

func mark_custom() -> void:
	preset = "custom"

# -------------------------------------------------------------------------
# Persistence
# -------------------------------------------------------------------------

func to_dict() -> Dictionary:
	return {
		"look_revision": LOOK_REVISION,
		"preset": preset,
		"msaa": msaa,
		"taa": taa,
		"ssao": ssao,
		"ssao_quality": ssao_quality,
		"ssil": ssil,
		"ssr": ssr,
		"glow": glow,
		"tonemap": tonemap,
		"exposure": exposure,
		"shadow_quality": shadow_quality,
		"shadow_distance": shadow_distance,
		"shadow_splits": shadow_splits,
		"volumetric_fog": volumetric_fog,
		"volumetric_fog_density": volumetric_fog_density,
		"volumetric_fog_anisotropy": volumetric_fog_anisotropy,
		"volumetric_fog_sky_affect": volumetric_fog_sky_affect,
		"depth_fog": depth_fog,
		"depth_fog_density": depth_fog_density,
		"clouds_enabled": clouds_enabled,
		"cloud_coverage": cloud_coverage,
		"cloud_density": cloud_density,
		"cloud_speed": cloud_speed,
		"reflection_probe": reflection_probe,
		"ssr_quality": ssr_quality,
		"gi_enabled": gi_enabled,
		"gi_mode": gi_mode,
		"gi_energy": gi_energy,
		"gi_bounce": gi_bounce,
		"gi_cascades": gi_cascades,
		"scale_3d": scale_3d,
		"max_fps": max_fps,
		"gi_half_res": gi_half_res,
		"gpu_diagnostics": gpu_diagnostics,
		"iso_depth_prepass": iso_depth_prepass,
		"iso_pipeline_mode": iso_pipeline_mode,
		"iso_fragment_subgroups": iso_fragment_subgroups,
		"iso_refresh": iso_refresh,
		"iso_cluster_mode": iso_cluster_mode,
		"iso_cluster_guards": iso_cluster_guards,
		"ssao_half_res": ssao_half_res,
		"shadow_16bit": shadow_16bit,
		"occlusion_culling": occlusion_culling,
		"lod_bias": lod_bias,
		"draft_editing": draft_editing,
		"renderer_preference": renderer_preference,
		"renderer_pending": renderer_pending,
		"renderer_attempt_at": renderer_attempt_at,
		"renderer_attempts": renderer_attempts,
		"renderer_ready": renderer_ready,
		"renderer_choice": renderer_preference,
		"risk_enabled": risk_enabled,
		"risk_boot": risk_boot,
		"risk_last_error": risk_last_error,
		"render_session": render_session,
	}

func load_preferences() -> void:
	if not FileAccess.file_exists(PATH):
		return
	var file := FileAccess.open(PATH, FileAccess.READ)
	if file == null:
		return
	var parsed: Variant = JSON.parse_string(file.get_as_text())
	file.close()
	if not parsed is Dictionary:
		return
	var raw := parsed as Dictionary
	for key in to_dict().keys():
		if raw.has(key):
			set(key, raw[key])
	if int(raw.get("look_revision", 1)) < LOOK_REVISION:
		volumetric_fog_density = 0.02
		volumetric_fog_anisotropy = 0.2
		volumetric_fog_sky_affect = 1.0
	preset = str(raw.get("preset", preset))
	if raw.has("renderer_preference"):
		renderer_preference = str(raw["renderer_preference"])
	elif raw.has("renderer_choice"):
		renderer_preference = str(raw["renderer_choice"])
	renderer_choice = renderer_preference
	# Missing keys keep the safe defaults; a value written by a future build
	# that this build does not understand cannot leave the probe stuck.
	risk_enabled = bool(raw.get("risk_enabled", false))
	risk_boot = str(raw.get("risk_boot", "idle"))
	if not risk_boot in ["idle", "probing", "proven"]:
		risk_boot = "idle"
	risk_last_error = str(raw.get("risk_last_error", ""))
	render_session = str(raw.get("render_session", ""))
	if not ISO_PIPELINE_MODES.has(iso_pipeline_mode):
		iso_pipeline_mode = "wait"
	if not iso_refresh in ISO_REFRESH_MODES:
		iso_refresh = "settle"
	if not ISO_CLUSTER_MODES.has(iso_cluster_mode):
		iso_cluster_mode = ISO_CLUSTER_DEFAULT
	if not ISO_SUBGROUP_MODES.has(iso_fragment_subgroups):
		iso_fragment_subgroups = "auto"

func save_preferences() -> void:
	var file := FileAccess.open(PATH, FileAccess.WRITE)
	if file == null:
		return
	file.store_string(JSON.stringify(to_dict(), "  "))
	file.close()

## Change one isolation switch. Unlike set_option() this never moves the
## graphics preset to Custom: the switches are a test tool, not a look.
func set_isolation(key: String, value: Variant) -> void:
	if not key in ["iso_depth_prepass", "iso_pipeline_mode", "iso_fragment_subgroups", "iso_refresh", "iso_cluster_mode", "iso_cluster_guards"]:
		return
	Diag.event("gpu", "isolation %s = %s" % [key, str(value)])
	set(key, value)
	save_preferences()
	write_boot_flags()
	apply_globals()
	Diag.set_context("isolation", isolation_summary())
	changed.emit()

func reset_isolation() -> void:
	iso_depth_prepass = true
	iso_pipeline_mode = "wait"
	iso_fragment_subgroups = "auto"
	iso_refresh = "settle"
	iso_cluster_mode = ISO_CLUSTER_DEFAULT
	iso_cluster_guards = true
	Diag.event("gpu", "isolation switches reset")
	save_preferences()
	write_boot_flags()
	apply_globals()
	Diag.set_context("isolation", isolation_summary())
	changed.emit()

func isolation_default() -> bool:
	return (iso_depth_prepass and iso_pipeline_mode == "wait" and iso_fragment_subgroups == "auto" and iso_refresh == "settle"
		and iso_cluster_mode == ISO_CLUSTER_DEFAULT and iso_cluster_guards
		and iso_fragment_subgroups_active == "auto" and iso_cluster_mode_active == ISO_CLUSTER_DEFAULT and iso_cluster_guards_active)

## Switches read by the engine only when the renderer starts.
func restart_pending() -> bool:
	return (iso_fragment_subgroups != iso_fragment_subgroups_active or iso_cluster_mode != iso_cluster_mode_active
		or iso_cluster_guards != iso_cluster_guards_active)

## Boot-time flags for engine patch 0012, read when the renderer starts.
func write_boot_flags(path: String = ISO_BOOT_PATH) -> void:
	var config := ConfigFile.new()
	config.set_value("gpu", "fragment_subgroups", int(ISO_SUBGROUP_MODES.get(iso_fragment_subgroups, 0)))
	config.set_value("gpu", "cluster_mode", int(ISO_CLUSTER_MODES.get(iso_cluster_mode, ISO_CLUSTER_MODES[ISO_CLUSTER_DEFAULT])))
	config.set_value("gpu", "no_cluster_guards", not iso_cluster_guards)
	config.save(path)

## Whether a subgroup mode leaves the operations on for this GPU, the same
## test patch 0015 makes on the device and vendor name.
func subgroups_effective(mode: String, adapter: String = "") -> bool:
	if mode == "on":
		return true
	if mode == "off":
		return false
	var gpu := adapter if adapter != "" else RenderingServer.get_video_adapter_name() + " " + RenderingServer.get_video_adapter_vendor()
	for name in ["Mali", "PowerVR", "ImgTec"]:
		if gpu.containsn(name):
			return false
	return true

## The boot switches as the engine will read them at the next renderer start.
func read_boot_state(path: String = ISO_BOOT_PATH) -> Dictionary:
	# A missing file or key means the engine default, which is the CPU build on
	# Android; "cluster_pass" from 0.2.7-0.2.9 is ignored by patch 0014.
	var state := {"fragment_subgroups": "auto", "cluster_mode": engine_cluster_default(), "cluster_guards": true}
	var config := ConfigFile.new()
	if config.load(path) != OK:
		return state
	# "no_subgroups" (0.2.7-0.3.0, always written) is ignored by patch 0015.
	var subgroup_index := int(config.get_value("gpu", "fragment_subgroups", 0))
	for name in ISO_SUBGROUP_MODES.keys():
		if int(ISO_SUBGROUP_MODES[name]) == subgroup_index:
			state["fragment_subgroups"] = name
	var mode_index := int(config.get_value("gpu", "cluster_mode", ISO_CLUSTER_MODES[engine_cluster_default()]))
	for name in ISO_CLUSTER_MODES.keys():
		if int(ISO_CLUSTER_MODES[name]) == mode_index:
			state["cluster_mode"] = name
	state["cluster_guards"] = not bool(config.get_value("gpu", "no_cluster_guards", false))
	return state

## What patch 0014 uses when the boot file has no cluster_mode key.
func engine_cluster_default(platform: String = OS.get_name()) -> String:
	return "cpu" if platform == "Android" else "msaa"

func isolation_summary() -> String:
	return "depth_prepass=%s pipelines=%s subgroups=%s refresh=%s cluster_mode=%s cluster_guards=%s" % [
		"on" if iso_depth_prepass else "off", iso_pipeline_mode,
		_boot_text(_subgroup_text(iso_fragment_subgroups_active), _subgroup_text(iso_fragment_subgroups)),
		iso_refresh,
		_boot_text(iso_cluster_mode_active, iso_cluster_mode),
		_boot_text("on" if iso_cluster_guards_active else "off", "on" if iso_cluster_guards else "off")]

func _subgroup_text(mode: String) -> String:
	var state := "on" if subgroups_effective(mode) else "off"
	return state if mode == state else "%s/%s" % [mode, state]

func _boot_text(active: String, wanted: String) -> String:
	return active if active == wanted else "%s (%s after restart)" % [active, wanted]

func set_option(key: String, value: Variant, save: bool = true) -> void:
	Diag.event("gfx", "%s = %s" % [key, str(value)])
	set(key, value)
	mark_custom()
	if save:
		save_preferences()
	apply_all()

## Draft quality is an interaction policy, not a render feature. Changing it
## never moves the graphics preset to Custom.
func set_draft_editing(enabled: bool) -> void:
	draft_editing = enabled
	save_preferences()
	changed.emit()


func render_optimization_profile(preset_override: String = "") -> Dictionary:
	var mode := preset_override if preset_override in ["fast", "balanced", "full"] else str(Prefs.get_value("render.opt_preset", "balanced"))
	if mode == "fast":
		return {
			"preset": "fast",
			"shadows": false,
			"gi": false,
			"ssao": false,
			"ssil": false,
			"ssr": false,
			"volumetric_fog": false,
			"msaa_cap": 1,
			"scale": 0.75,
		}
	if mode == "full":
		return {
			"preset": "full",
			"shadows": true,
			"gi": gi_enabled,
			"ssao": ssao,
			"ssil": ssil,
			"ssr": ssr,
			"volumetric_fog": volumetric_fog,
			"msaa_cap": 3,
			"scale": 1.0,
		}
	return {
		"preset": "balanced",
		"shadows": bool(Prefs.get_value("render.opt_shadows", true)),
		"gi": bool(Prefs.get_value("render.opt_gi", false)),
		"ssao": ssao,
		"ssil": false,
		"ssr": false,
		"volumetric_fog": false,
		"msaa_cap": 2,
		"scale": clampf(float(Prefs.get_value("render.opt_scale", 1.0)), 0.5, 1.0),
	}

const RENDERERS := ["forward_plus", "mobile", "gl_compatibility"]

func renderer_label(value: String) -> String:
	match value:
		"forward_plus":
			return "Forward+"
		"mobile":
			return "Mobile"
		"gl_compatibility":
			return "Compatibility"
	return value

func set_renderer_choice(value: String) -> void:
	if value not in RENDERERS:
		return
	renderer_preference = value
	renderer_choice = value
	save_preferences()

func set_renderer_preference(value: String) -> void:
	set_renderer_choice(value)

func default_environment(env: Environment) -> void:
	## The studio environment, kept close to a stock Godot Environment so the
	## picture behaves like any Godot scene: the world (dark, studio sky or
	## HDRI) is the only ambient and reflection source, glow only blooms HDR
	## highlights, and no colour grading is applied on top of the tonemapper.
	## Called once when the preview viewport is built.
	env.background_mode = Environment.BG_SKY
	env.background_energy_multiplier = 1.0

	var sky_material := ShaderMaterial.new()
	sky_material.shader = STUDIO_SKY
	var sky := Sky.new()
	sky.sky_material = sky_material
	# 256 px radiance everywhere (Godot's default). 128 px on phones made glossy
	# reflections of the sky and HDRI visibly blurred and blocky.
	sky.radiance_size = Sky.RADIANCE_SIZE_256
	# Never let Godot pick PROCESS_MODE_REALTIME for the studio sky. Realtime
	# re-renders the radiance octmap and runs the whole compute octmap filter
	# chain every frame on Forward+, the largest fixed per-frame GPU cost in
	# live render and every export. Incremental spreads the importance-sampled
	# update over a few frames and only runs when the sky (light, HDRI, clouds)
	# changes.
	sky.process_mode = Sky.PROCESS_MODE_INCREMENTAL

	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_BG
	env.ambient_light_sky_contribution = 1.0
	env.ambient_light_energy = 1.0
	env.reflected_light_source = Environment.REFLECTION_SOURCE_BG

	env.tonemap_mode = Environment.TONE_MAPPER_AGX
	# Exposure is owned by the persisted Gfx preference and applied by
	# apply_environment() below, so do not set a second value here.

	# Godot's default SSAO. light_affect stays 0 so AO only darkens ambient
	# light, never direct light (a lit face must not get a dark halo).
	env.ssao_enabled = renderer_name() != "mobile"
	env.ssao_radius = 1.0
	env.ssao_intensity = 2.0
	env.ssao_power = 1.5
	env.ssao_detail = 0.5
	env.ssao_horizon = 0.06
	env.ssao_sharpness = 0.98
	env.ssao_light_affect = 0.0
	env.ssao_ao_channel_affect = 0.0

	env.ssil_enabled = false
	env.ssr_enabled = false

	# Godot 4.7 glow defaults: screen blend, HDR threshold 1.0 and no bloom,
	# so only values above white glow. The old soft-light blend with bloom
	# brightened every surface and turned lit fog white.
	env.glow_enabled = true
	env.glow_intensity = 0.3
	env.glow_strength = 1.0
	env.glow_mix = 0.05
	env.glow_bloom = 0.0
	env.glow_blend_mode = Environment.GLOW_BLEND_MODE_SCREEN
	env.glow_hdr_threshold = 1.0
	env.glow_hdr_scale = 2.0

	env.adjustment_enabled = false

	env.volumetric_fog_enabled = false
	env.fog_enabled = false
	apply_environment(env)
