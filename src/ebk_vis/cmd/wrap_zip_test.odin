package main

import vis "../"
import ct "../../corner_table"

import "core:fmt"
import "core:math/linalg"
import "core:os"
import "core:testing"

/*
A ZIP must merge the two wrapped copies of the shared edge without snapping the
pair to the final decoded geometry. The older triangle is authoritative and must
not move; only the newer (zipped) triangle may adjust, and afterwards both
endpoints of the shared edge must coincide exactly.
*/
@(test)
test_wrap_zip_merges_only_newer_triangle :: proc(t: ^testing.T) {
	meshes := []string{
		"paper.obj",
		"box.obj",
		"cesars_torus.obj",
		"multiple_meshes.obj",
	}
	total_zip := 0
	total_glue := 0
	tmp, tmp_err := os.temp_dir(context.allocator)
	defer delete(tmp)
	if tmp_err != nil {
		testing.expectf(t, false, "cannot locate temp directory: %v", tmp_err)
		return
	}

	for name in meshes {
		path := fmt.aprintf("%s../../../assets/simple/%s", #directory, name)
		defer delete(path)

		results := vis.run(path, tmp)
		if len(results.results) < 2 {
			vis.destroy_results(&results)
			testing.expectf(t, false, "no decompression result for %s", name)
			continue
		}

		r := results.results[1]
		log := r.log

		lo := ct.Vec3{1e30, 1e30, 1e30}
		hi := ct.Vec3{-1e30, -1e30, -1e30}
		for p in r.mesh.pos {
			lo = {min(lo.x, p.x), min(lo.y, p.y), min(lo.z, p.z)}
			hi = {max(hi.x, p.x), max(hi.y, p.y), max(hi.z, p.z)}
		}
		d := hi - lo
		scene_radius := max(max(abs(d.x), abs(d.y)), abs(d.z)) / 2
		jitter := max(scene_radius, 0.001) * 2 * DISPLAY_JITTER_FRACTION

		pb: vis.Playback
		vis.reset_playback(&pb, log)

		for ev, i in log.events {
			if ev.kind != .ZIP && ev.kind != .GLUE {
				continue
			}
			kind := ev.kind == .ZIP ? "zip" : "glue"
			if ev.kind == .ZIP {
				total_zip += 1
			} else {
				total_glue += 1
			}
			ta := ev.a / 3
			tb := ev.b / 3
			older := min(ta, tb)
			newer := max(ta, tb)
			if older == newer {
				continue
			}

			vis.seek_playback(&pb, log, i - 1)
			oa0, ob0, oc0, ok_older := triangle_positions(&pb, &r.mesh, older, jitter)
			na0, nb0, nc0, ok_newer := triangle_positions(&pb, &r.mesh, newer, jitter)
			if !ok_older || !ok_newer {
				continue
			}
			ca := ct.Corner(ev.a)
			cb := ct.Corner(ev.b)
			pre1 := linalg.length(
				wrap_corner_position(&pb, &r.mesh, int(ct.next(ca)), jitter) -
				wrap_corner_position(&pb, &r.mesh, int(ct.prev(cb)), jitter),
			)
			pre2 := linalg.length(
				wrap_corner_position(&pb, &r.mesh, int(ct.prev(ca)), jitter) -
				wrap_corner_position(&pb, &r.mesh, int(ct.next(cb)), jitter),
			)

			vis.seek_playback(&pb, log, i)
			oa1, ob1, oc1, _ := triangle_positions(&pb, &r.mesh, older, jitter)
			na1, nb1, nc1, _ := triangle_positions(&pb, &r.mesh, newer, jitter)
			post1 := linalg.length(
				wrap_corner_position(&pb, &r.mesh, int(ct.next(ca)), jitter) -
				wrap_corner_position(&pb, &r.mesh, int(ct.prev(cb)), jitter),
			)
			post2 := linalg.length(
				wrap_corner_position(&pb, &r.mesh, int(ct.prev(ca)), jitter) -
				wrap_corner_position(&pb, &r.mesh, int(ct.next(cb)), jitter),
			)

			older_stable :=
				vec_close(oa0, oa1) && vec_close(ob0, ob1) && vec_close(oc0, oc1)
			newer_changed :=
				!vec_close(na0, na1) || !vec_close(nb0, nb1) || !vec_close(nc0, nc1)
			detached_before := pre1 > 1e-4 || pre2 > 1e-4
			merged_after := post1 <= 1e-4 && post2 <= 1e-4
			moved := max(
				linalg.length(na0 - na1),
				max(linalg.length(nb0 - nb1), linalg.length(nc0 - nc1)),
			)
			final_a := r.mesh.pos[int(r.mesh.c2v[3 * newer])]
			final_b := r.mesh.pos[int(r.mesh.c2v[3 * newer + 1])]
			final_c := r.mesh.pos[int(r.mesh.c2v[3 * newer + 2])]
			snapped_to_final :=
				vec_close(na1, final_a) &&
				vec_close(nb1, final_b) &&
				vec_close(nc1, final_c)

			testing.expectf(
				t,
				older_stable,
				"%s %s %d: older triangle %d moved",
				name,
				kind,
				i,
				older,
			)
			testing.expectf(
				t,
				merged_after,
				"%s %s %d: shared edge did not merge (%f, %f)",
				name,
				kind,
				i,
				post1,
				post2,
			)
			testing.expectf(
				t,
				!detached_before || newer_changed,
				"%s %s %d: detached shared edge did not move the newer triangle",
				name,
				kind,
				i,
			)
			// A merge may legitimately land on final coords when no jitter is used,
			// but a visibly detached merge must not move more than the peel scale.
			testing.expectf(
				t,
				!detached_before || !snapped_to_final || moved <= jitter * 0.5,
				"%s %s %d: detached merge snapped unexpectedly to final decoded geometry",
				name,
				kind,
				i,
			)
			testing.expectf(
				t,
				moved <= jitter * 2 + 0.001,
				"%s %s %d: newer triangle moved too far (%f > %f)",
				name,
				kind,
				i,
				moved,
				jitter * 2,
			)
		}
		vis.destroy_playback(&pb)
		vis.destroy_results(&results)
	}
	testing.expectf(t, total_zip > 0, "no ZIP events exercised")
	testing.expectf(t, total_glue > 0, "no GLUE events exercised")
}

/*
The peel offset walks merged corner groups, so evaluating every corner without
memoization revisits the same corners exponentially (the W&Z decompression
freeze). This locks in the per-state cache: one pass fills it completely, a
second pass on the same playback state returns equal positions without
invalidating it.
*/
@(test)
test_wrap_zip_corner_positions_are_memoized :: proc(t: ^testing.T) {
	tmp, tmp_err := os.temp_dir(context.allocator)
	defer delete(tmp)
	if tmp_err != nil {
		testing.expectf(t, false, "cannot locate temp directory: %v", tmp_err)
		return
	}
	path := fmt.aprintf("%s../../../assets/simple/cesars_torus.obj", #directory)
	defer delete(path)
	results := vis.run(path, tmp)
	defer vis.destroy_results(&results)
	if len(results.results) < 2 {
		testing.expectf(t, false, "no decompression result for cesars_torus.obj")
		return
	}
	r := results.results[1]

	lo := ct.Vec3{1e30, 1e30, 1e30}
	hi := ct.Vec3{-1e30, -1e30, -1e30}
	for p in r.mesh.pos {
		lo = {min(lo.x, p.x), min(lo.y, p.y), min(lo.z, p.z)}
		hi = {max(hi.x, p.x), max(hi.y, p.y), max(hi.z, p.z)}
	}
	d := hi - lo
	scene_radius := max(max(abs(d.x), abs(d.y)), abs(d.z)) / 2
	jitter := max(scene_radius, 0.001) * 2 * DISPLAY_JITTER_FRACTION

	// Latest connectivity state: all merges applied, no vertex snapped yet.
	target := -1
	for ev, i in r.log.events {
		if ev.phase == .GEOMETRY {
			target = i - 1
			break
		}
	}
	if target < 0 {
		testing.expectf(t, false, "no geometry phase boundary")
		return
	}
	pb: vis.Playback
	defer vis.destroy_playback(&pb)
	vis.seek_playback(&pb, r.log, target)

	first := make([]ct.Vec3, len(r.mesh.c2v))
	defer delete(first)
	for corner in 0 ..< len(r.mesh.c2v) {
		first[corner] = wrap_corner_position(&pb, &r.mesh, corner, jitter)
	}
	testing.expectf(
		t,
		len(pb.corner_pos_cache) == len(r.mesh.c2v),
		"corner position cache not sized to the mesh (%d != %d)",
		len(pb.corner_pos_cache),
		len(r.mesh.c2v),
	)
	cached := len(pb.corner_pos_state) == len(r.mesh.c2v)
	for state in pb.corner_pos_state {
		if state != 2 {
			cached = false
			break
		}
	}
	testing.expectf(t, cached, "every corner must be memoized after one full pass")

	serial := pb.corner_pos_serial
	for corner in 0 ..< len(r.mesh.c2v) {
		second := wrap_corner_position(&pb, &r.mesh, corner, jitter)
		testing.expectf(
			t,
			vec_close(second, first[corner]),
			"corner %d changed between identical evaluations",
			corner,
		)
	}
	testing.expectf(
		t,
		pb.corner_pos_serial == serial,
		"cache was invalidated without a playback state change",
	)
}

@(test)
test_wrap_zip_geometry_phase_keeps_positions :: proc(t: ^testing.T) {
	meshes := []string{"paper.obj", "box.obj", "cesars_torus.obj"}
	tmp, tmp_err := os.temp_dir(context.allocator)
	defer delete(tmp)
	if tmp_err != nil {
		testing.expectf(t, false, "cannot locate temp directory: %v", tmp_err)
		return
	}

	for name in meshes {
		path := fmt.aprintf("%s../../../assets/simple/%s", #directory, name)
		defer delete(path)

		results := vis.run(path, tmp)
		if len(results.results) < 2 {
			vis.destroy_results(&results)
			testing.expectf(t, false, "no decompression result for %s", name)
			continue
		}
		r := results.results[1]
		lo := ct.Vec3{1e30, 1e30, 1e30}
		hi := ct.Vec3{-1e30, -1e30, -1e30}
		for p in r.mesh.pos {
			lo = {min(lo.x, p.x), min(lo.y, p.y), min(lo.z, p.z)}
			hi = {max(hi.x, p.x), max(hi.y, p.y), max(hi.z, p.z)}
		}
		d := hi - lo
		scene_radius := max(max(abs(d.x), abs(d.y)), abs(d.z)) / 2
		jitter := max(scene_radius, 0.001) * 2 * DISPLAY_JITTER_FRACTION

		first_geom := -1
		for ev, i in r.log.events {
			if ev.phase == .GEOMETRY {
				first_geom = i
				break
			}
		}
		if first_geom <= 0 {
			vis.destroy_results(&results)
			testing.expectf(t, false, "%s: no geometry phase boundary", name)
			continue
		}

		pb_before: vis.Playback
		pb_after: vis.Playback
		vis.seek_playback(&pb_before, r.log, first_geom - 1)
		vis.seek_playback(&pb_after, r.log, first_geom)
		defer vis.destroy_playback(&pb_before)
		defer vis.destroy_playback(&pb_after)

		checked := 0
		for corner in 0 ..< len(r.mesh.c2v) {
			v := int(r.mesh.c2v[corner])
			if v < 0 || v >= len(pb_after.vertex_done) || pb_after.vertex_done[v] {
				continue
			}
			before := wrap_corner_position(&pb_before, &r.mesh, corner, jitter)
			after := wrap_corner_position(&pb_after, &r.mesh, corner, jitter)
			testing.expectf(
				t,
				vec_close(before, after),
				"%s corner %d (v%d): jumped at geometry start (%v -> %v)",
				name,
				corner,
				v,
				before,
				after,
			)
			checked += 1
		}
		vis.destroy_results(&results)
		testing.expectf(t, checked > 0, "%s: no undecoded corners checked", name)
	}
}
