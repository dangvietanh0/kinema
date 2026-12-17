extends SceneTree
## Regenerates the binary FontFile resources used by the Prodot Studio Basalt preset.
## Run from the project root:
##   godot --headless --path studio --script res://tools/make_fontdata.gd
## `.fontdata` loads without an editor import pass, so a reimport cannot
## rewrite the Android contract.

const FONTS := [
	["IBMPlexSans-Regular.ttf", "IBMPlexSans-Regular.fontdata"],
	["IBMPlexSans-Medium.ttf", "IBMPlexSans-Medium.fontdata"],
	["IBMPlexSans-SemiBold.ttf", "IBMPlexSans-SemiBold.fontdata"],
	["IBMPlexMono-Regular.ttf", "IBMPlexMono-Regular.fontdata"],
]

func _initialize() -> void:
	for entry in FONTS:
		var source := "res://assets/fonts/%s" % entry[0]
		var target := "res://assets/fonts/%s" % entry[1]
		var font := FontFile.new()
		var err := font.load_dynamic_font(source)
		if err == OK:
			err = ResourceSaver.save(font, target)
		if err != OK:
			printerr("Prodot Studio: could not build %s (error %d)." % [target, err])
			quit(1)
			return
		print("Prodot Studio: wrote ", target)
	quit()
