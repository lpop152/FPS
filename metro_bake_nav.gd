extends SceneTree

## Offline bake: carve the station's solid wall footprints out of the exported
## nav grid and save the result as a normal Godot resource. Runtime regions do
## not reliably register a NavigationMesh that was assembled in the same frame.

func _initialize() -> void:
	await process_frame
	var packed: PackedScene = load("res://maps/PixelDriftMetro/Scenes/Demo.tscn") as PackedScene
	var station: Node = packed.instantiate()
	root.add_child(station)
	var metro_script: Script = load("res://scripts/MetroMap.gd") as Script
	var metro: Node3D = metro_script.new() as Node3D
	root.add_child(metro)
	var source: NavigationMesh = load("res://maps/PixelDriftMetro/metro_nav.tres") as NavigationMesh
	var obstacles: Array[Dictionary] = metro.call("_prepare_world_collision", station, source, true)
	var carved: NavigationMesh = metro.call("_carve_navmesh", source, obstacles)
	var err: int = ResourceSaver.save(carved, "res://maps/PixelDriftMetro/metro_nav_carved.tres")
	print("BAKE err=", err, " source=", source.get_polygon_count(),
		" carved=", carved.get_polygon_count(), " obstacles=", obstacles.size())
	quit()
