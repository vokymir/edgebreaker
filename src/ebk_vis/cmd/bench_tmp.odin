package main

import vis "../"
import ct "../../corner_table"
import ebk "../../ebk"

import "core:fmt"
import "core:math/linalg"
import "core:os"
import "core:time"

bench_wz :: proc(obj_path, trace_path: string) {
	mesh: ct.Corner_Table
	ct.init(&mesh)
	defer ct.destroy(&mesh)
	fmt.printfln("loading mesh %s", obj_path)
	load_t := time.now()
	if !ct.load(&mesh, obj_path) {
		fmt.printfln("cannot load %s", obj_path)
		return
	}
	fmt.printfln("loaded mesh in %v: %d triangles", time.since(load_t), len(mesh.c2v) / 3)
	log, ok := ebk.load_trace(trace_path)
	if !ok {
		fmt.printfln("cannot load %s", trace_path)
		return
	}
	defer ebk.destroy_trace_log(&log)

	pb: vis.Playback
	defer vis.destroy_playback(&pb)
	vis.reset_playback(&pb, log)

	geom_start := -1
	for ev, i in log.events {
		if ev.kind == .PHASE && ev.text == "GEOMETRY" {
			geom_start = i
			break
		}
	}
	targets := []int{geom_start - 1, geom_start + 1000, len(log.events) - 1}
	jitter := f32(0.01)
	n_tri := len(mesh.c2v) / 3

	for target in targets {
		fmt.printfln("seek target %d", target)
		vis.seek_playback(&pb, log, target)
		for pass in 0 ..< 3 {
			sum: f32
			t := time.now()
			for ti in 0 ..< n_tri {
				if !vis.visible_triangle(&pb, ti) {
					continue
				}
				a, b, c, ok := triangle_positions(&pb, &mesh, ti, jitter)
				if ok {
					sum += a.x + b.y + c.z
				}
				for e in 0 ..< 3 {
					corner := ct.Corner(3 * ti + e)
					p := wrap_corner_position(&pb, &mesh, int(ct.next(corner)), jitter)
					q := wrap_corner_position(&pb, &mesh, int(ct.prev(corner)), jitter)
					sum += p.x + q.y
				}
			}
			elapsed := time.since(t)
			fmt.printfln(
				"target %d pass %d: positions+edges %v (sum %.3f, step %d, phase %v)",
				target,
				pass,
				elapsed,
				sum,
				pb.current_step,
				pb.phase,
			)
		}
	}
}

main_bench :: proc() {
	if len(os.args) < 4 || os.args[1] != "--bench" {
		return
	}
	bench_wz(os.args[2], os.args[3])
	os.exit(0)
}

/*
Temporary replacement for `odin test src/ebk_vis/cmd` (the Windows Odin test
runner aborts before running any test). Mirrors the ZIP/GLUE and geometry
boundary assertions in wrap_zip_test.odin so the position cache can be checked.
*/
verify_wrap_zip :: proc() -> bool {
	meshes := []string{"paper.obj", "box.obj", "cesars_torus.obj", "multiple_meshes.obj"}
	tmp, tmp_err := os.temp_dir(context.allocator)
	defer delete(tmp)
	if tmp_err != nil {
		fmt.printfln("verify: no temp dir: %v", tmp_err)
		return false
	}
	ok := true
	total_zip := 0
	total_glue := 0
	for name in meshes {
		path := fmt.aprintf("%s../../../assets/simple/%s", #directory, name)
		defer delete(path)
		results := vis.run(path, tmp)
		if len(results.results) < 2 {
			fmt.printfln("verify: %s has no decompression result", name)
			vis.destroy_results(&results)
			ok = false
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

		pb: vis.Playback
		vis.reset_playback(&pb, r.log)
		for ev, i in r.log.events {
			if ev.kind != .ZIP && ev.kind != .GLUE {
				continue
			}
			if ev.kind == .ZIP {total_zip += 1} else {total_glue += 1}
			ta := ev.a / 3
			tb := ev.b / 3
			older := min(ta, tb)
			newer := max(ta, tb)
			if older == newer {
				continue
			}
			vis.seek_playback(&pb, r.log, i - 1)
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
			vis.seek_playback(&pb, r.log, i)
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
			if !older_stable {
				fmt.printfln("verify: %s event %d older triangle moved", name, i)
				ok = false
			}
			if !merged_after {
				fmt.printfln("verify: %s event %d edge not merged (%f %f)", name, i, post1, post2)
				ok = false
			}
			if detached_before && !newer_changed {
				fmt.printfln("verify: %s event %d detached edge did not move newer", name, i)
				ok = false
			}
			if moved > jitter * 2 + 0.001 {
				fmt.printfln("verify: %s event %d newer moved too far (%f)", name, i, moved)
				ok = false
			}
		}

		first_geom := -1
		for ev, i in r.log.events {
			if ev.phase == .GEOMETRY {
				first_geom = i
				break
			}
		}
		if first_geom > 0 {
			pb_before: vis.Playback
			pb_after: vis.Playback
			vis.seek_playback(&pb_before, r.log, first_geom - 1)
			vis.seek_playback(&pb_after, r.log, first_geom)
			checked := 0
			for corner in 0 ..< len(r.mesh.c2v) {
				v := int(r.mesh.c2v[corner])
				if v < 0 || v >= len(pb_after.vertex_done) || pb_after.vertex_done[v] {
					continue
				}
				before := wrap_corner_position(&pb_before, &r.mesh, corner, jitter)
				after := wrap_corner_position(&pb_after, &r.mesh, corner, jitter)
				if !vec_close(before, after) {
					fmt.printfln("verify: %s corner %d jumped at geometry start", name, corner)
					ok = false
				}
				checked += 1
			}
			fmt.printfln("verify: %s geometry boundary checked %d corners", name, checked)
			vis.destroy_playback(&pb_before)
			vis.destroy_playback(&pb_after)
		}
		vis.destroy_playback(&pb)
		vis.destroy_results(&results)
	}
	fmt.printfln("verify: zip %d glue %d -> %s", total_zip, total_glue, ok ? "OK" : "FAILED")
	return ok
}

main_verify :: proc() {
	if len(os.args) < 2 || os.args[1] != "--verify" {
		return
	}
	ok := verify_wrap_zip()
	os.exit(0 if ok else 1)
}
