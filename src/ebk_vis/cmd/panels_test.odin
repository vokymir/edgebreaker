package main

import "core:testing"
import rl "vendor:raylib"

@(test)
test_frontmost_panel_respects_z_order :: proc(t: ^testing.T) {
	back := Panel{rect = {0, 0, 120, 120}, open = true, z = 1}
	front := Panel{rect = {40, 40, 140, 140}, open = true, z = 2}
	panels := [?]^Panel{&back, &front}

	testing.expectf(t, frontmost_panel(panels[:], rl.Vector2{50, 50}) == &front,
		"overlap should belong to the higher-z panel")
	testing.expectf(t, frontmost_panel(panels[:], rl.Vector2{10, 10}) == &back,
		"the visible part of the lower panel should still be reachable")
	testing.expectf(t, frontmost_panel(panels[:], rl.Vector2{400, 400}) == nil,
		"empty space should not hit a panel")

	front.open = false
	testing.expectf(t, frontmost_panel(panels[:], rl.Vector2{50, 50}) == &back,
		"a closed panel must not capture input")
}

@(test)
test_step_bar_maps_mouse_position_to_event :: proc(t: ^testing.T) {
	track := rl.Rectangle{10, 0, 100, 20}

	testing.expectf(t, step_from_position(10, track, 11) == 0, "left edge should seek to the first event")
	testing.expectf(t, step_from_position(60, track, 11) == 5, "midpoint should seek to the middle event")
	testing.expectf(t, step_from_position(110, track, 11) == 10, "right edge should seek to the last event")
	testing.expectf(t, step_from_position(-40, track, 11) == 0, "drag left of the track should clamp")
	testing.expectf(t, step_from_position(400, track, 11) == 10, "drag right of the track should clamp")
}
