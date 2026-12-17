extends RefCounted
## Shared pieces of the diagnostics UI: the "closed unexpectedly" notice and
## the report export flow used by the shell and the Settings page.


## Body of the notice shown after a launch that did not end cleanly.
static func crash_notice_body(previous: Dictionary) -> Control:
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 8)
	var summary := Kit.label("The last session %s." % Diag.previous_summary(), Kit.TYPE_BODY, Kit.TEXT)
	summary.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(summary)
	var detail_lines: PackedStringArray = []
	var started := str(previous.get("started", ""))
	if started != "":
		detail_lines.append("Started %s · ran %.0f s · version %s" % [started, float(previous.get("uptime_sec", 0.0)), str(previous.get("version", ""))])
	var problems: Array = previous.get("problems", [])
	for p in problems.slice(maxi(0, problems.size() - 3)):
		detail_lines.append(_short(str(p)))
	var last := str(previous.get("last_line", ""))
	if last != "" and problems.is_empty():
		detail_lines.append(_short(last))
	if not detail_lines.is_empty():
		var detail := Kit.mono_label("\n".join(detail_lines))
		detail.autowrap_mode = TextServer.AUTOWRAP_ARBITRARY
		detail.add_theme_color_override("font_color", Kit.TEXT_MUTED)
		box.add_child(detail)
	var hint := Kit.label("Its log, heartbeat and the system's crash record were kept. Export a diagnostics report to share them; Settings › Diagnostics has the full history.", Kit.TYPE_CAPTION, Kit.TEXT_DIM)
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(hint)
	return box


static func show_crash_notice(overlay: Node) -> void:
	if overlay == null or not overlay.has_method("show_modal"):
		return
	Diag.note("ui", "crash notice shown")
	overlay.show_modal("Prodot Studio closed unexpectedly", "", crash_notice_body(Diag.previous), [
		{"text": "Dismiss", "compact": true},
		{
			"text": "Export report",
			"icon": "download",
			"primary": true,
			"callback": func() -> void: export_with_feedback(overlay),
		},
	])


## Export a report and tell the user where it went.
static func export_with_feedback(overlay: Node) -> Dictionary:
	var result := Diag.export_report()
	var message := ""
	if not bool(result.get("ok", false)):
		message = "Could not write the report: " + str(result.get("error", ""))
	elif str(result.get("shared_path", "")) != "":
		message = "Report saved to Documents/Prodot Studio/diagnostics"
	elif str(result.get("error", "")) != "":
		message = "Report kept in app storage (%s)" % str(result.get("error", ""))
	else:
		message = "Report saved: " + str(result.get("abs_path", result.get("path", "")))
		DisplayServer.clipboard_set(str(result.get("abs_path", "")))
	if overlay != null and overlay.has_method("toast"):
		var ok := bool(result.get("ok", false))
		overlay.call_deferred("toast", message, "check" if ok else "triangle-alert", Kit.SUCCESS if ok else Kit.DANGER)
	return result


static func _short(line: String) -> String:
	var flat := line.replace("\n", " ").strip_edges()
	while flat.contains("  "):
		flat = flat.replace("  ", " ")
	return flat.substr(0, 220)
