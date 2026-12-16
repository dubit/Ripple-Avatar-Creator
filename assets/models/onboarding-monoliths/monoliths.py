# Onboarding monoliths: stone columns with a chunky numeral carved out of the top.
# Run: blender -b -P monoliths.py -- <outdir>
# Units: 1 Blender unit = 1 stud. Front = -Y (the face panel side). Up = +Z.
import bpy, bmesh, math, random, sys
from mathutils import Vector

OUT = sys.argv[sys.argv.index("--") + 1]
FONT = "C:/Windows/Fonts/ariblk.ttf"

W = 10.0        # width (X)
D = 3.0         # depth (Y)
BODY_H = 20.5   # body: the face panel's area (front stays flat)
NUM_H = 7.5     # numeral height
NUM_W = 8.6     # widest numeral (2, 3, 4); 1 gets the same stretch
PLATE_D = 1.0   # back plate behind the numeral
TOP = BODY_H + NUM_H
COLOURS = [(0.55, 0.50, 0.44), (0.36, 0.36, 0.36), (0.72, 0.69, 0.63), (0.12, 0.12, 0.13)]


def body_mesh(name):
    """Body + back plate as one solid: the side profile (Y,Z) extruded along X."""
    profile = [(-D / 2, 0), (D / 2, 0), (D / 2, TOP), (D / 2 - PLATE_D, TOP), (D / 2 - PLATE_D, BODY_H), (-D / 2, BODY_H)]
    bm = bmesh.new()
    left = [bm.verts.new((-W / 2, y, z)) for y, z in profile]
    right = [bm.verts.new((W / 2, y, z)) for y, z in profile]
    bm.faces.new(list(reversed(left)))
    bm.faces.new(right)
    n = len(profile)
    for i in range(n):
        j = (i + 1) % n
        bm.faces.new((left[i], left[j], right[j], right[i]))
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    return bm


def slice_off(bm, point, normal):
    """Remove everything on the normal's side of a plane, and cap the hole."""
    normal = Vector(normal).normalized()
    geom = bm.verts[:] + bm.edges[:] + bm.faces[:]
    res = bmesh.ops.bisect_plane(bm, geom=geom, plane_co=Vector(point), plane_no=normal, clear_outer=True)
    cut_edges = [e for e in res["geom_cut"] if isinstance(e, bmesh.types.BMEdge)]
    if cut_edges:
        bmesh.ops.edgeloop_fill(bm, edges=cut_edges)
    bmesh.ops.dissolve_degenerate(bm, edges=bm.edges[:], dist=1e-4)


def stone(n):
    rng = random.Random(7 * n + 3)
    bm = body_mesh(f"Monolith{n}")
    xs = (-1, 1)
    # Shallow hewn facets on the sides and back: a plane a little inside the
    # face, tilted a degree or two, so each side breaks into two or three planes.
    for sx in xs:
        for _ in range(2):
            z = rng.uniform(3, BODY_H - 3)
            d = rng.uniform(0.06, 0.16)
            t = math.radians(rng.uniform(0.8, 2.0)) * rng.choice((-1, 1))
            slice_off(bm, (sx * (W / 2 - d), 0, z), (sx * math.cos(t), rng.uniform(-0.02, 0.02), math.sin(t)))
    for _ in range(2):
        z = rng.uniform(3, TOP - 3)
        d = rng.uniform(0.05, 0.12)
        t = math.radians(rng.uniform(0.8, 1.6)) * rng.choice((-1, 1))
        slice_off(bm, (rng.uniform(-2, 2), D / 2 - d, z), (rng.uniform(-0.02, 0.02), math.cos(t), math.sin(t)))
    # Vertical edges: wedge chips that start somewhere up the edge and deepen
    # towards the bottom (or top), so the edge reads as broken, not bevelled.
    for sx in xs:
        for sy in (-1, 1):
            if rng.random() < 0.8:
                z0 = rng.uniform(2.5, 7.0) if sy > 0 else rng.uniform(1.2, 3.0)
                deep = rng.uniform(0.6, 1.2) if sy > 0 else rng.uniform(0.25, 0.45)
                tilt = deep / z0
                p = (sx * W / 2, sy * D / 2, z0)
                slice_off(bm, p, (sx * 0.707, sy * 0.707, -tilt * 1.414))
    # One long sliver chip high up a back edge.
    sx = rng.choice(xs)
    z0 = rng.uniform(BODY_H - 9, BODY_H - 4)
    slice_off(bm, (sx * W / 2, D / 2, z0), (sx * 0.707, 0.707, rng.uniform(0.05, 0.09)))
    # Bottom corners: little tetrahedral knocks.
    for sx in xs:
        for sy in (-1, 1):
            if rng.random() < 0.7:
                k = rng.uniform(0.5, 1.1)
                slice_off(bm, (sx * (W / 2 - k), sy * D / 2, 0), (sx * 1.0, sy * rng.uniform(0.6, 1.4), -rng.uniform(0.8, 1.6)))
    # The plate's top corners knocked off.
    for sx in xs:
        if rng.random() < 0.85:
            k = rng.uniform(0.3, 0.6)
            slice_off(bm, (sx * (W / 2 - k), D / 2, TOP), (sx * 1.0, rng.uniform(0.1, 0.6), rng.uniform(0.9, 1.4)))
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    me = bpy.data.meshes.new(f"Monolith{n}")
    bm.to_mesh(me)
    bm.free()
    o = bpy.data.objects.new(f"Monolith{n}", me)
    bpy.context.collection.objects.link(o)
    return o


def numeral(n):
    bpy.ops.object.text_add(location=(0, 0, 0))
    t = bpy.context.object
    t.data.body = str(n)
    t.data.font = bpy.data.fonts.load(FONT)
    t.data.resolution_u = 20
    t.data.extrude = 0.5
    t.data.bevel_depth = 0.02
    t.data.bevel_resolution = 2
    t.data.align_x = "CENTER"
    bpy.ops.object.convert(target="MESH")
    o = bpy.context.object
    o.name = f"Numeral{n}"
    o.rotation_euler = (math.radians(90), 0, 0)
    bpy.ops.object.transform_apply(rotation=True)

    def bounds():
        bb = [Vector(v) for v in o.bound_box]
        lo = Vector((min(v.x for v in bb), min(v.y for v in bb), min(v.z for v in bb)))
        hi = Vector((max(v.x for v in bb), max(v.y for v in bb), max(v.z for v in bb)))
        return lo, hi

    lo, hi = bounds()
    size = hi - lo
    s = NUM_H / size.z
    X_STRETCH = min(1.45, NUM_W / (size.x * s)) if n != 1 else STRETCH_1
    # Relief: from the body's front back to the plate (a hair into it).
    o.scale = (s * X_STRETCH, (D - PLATE_D + 0.02) / size.y, s)
    bpy.ops.object.transform_apply(scale=True)
    lo, hi = bounds()
    o.location = (-(lo.x + hi.x) / 2, -D / 2 - lo.y, BODY_H - lo.z)
    bpy.ops.object.transform_apply(location=True)
    bm = bmesh.new()
    bm.from_mesh(o.data)
    bmesh.ops.remove_doubles(bm, verts=bm.verts, dist=1e-4)
    bmesh.ops.triangulate(bm, faces=bm.faces, quad_method="BEAUTY", ngon_method="BEAUTY")
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    bm.to_mesh(o.data)
    bm.free()
    return o


def boolean_notch(o, rng, at, size, rot):
    # A faceted lump (icosphere, jittered): bites with rock-like facets.
    bpy.ops.mesh.primitive_ico_sphere_add(subdivisions=1, radius=0.5, location=at)
    c = bpy.context.object
    for v in c.data.vertices:
        v.co *= rng.uniform(0.8, 1.2)
    c.scale = size
    c.rotation_euler = [math.radians(r) for r in rot]
    m = o.modifiers.new("notch", "BOOLEAN")
    m.operation = "DIFFERENCE"
    m.solver = "EXACT"
    m.object = c
    bpy.context.view_layer.objects.active = o
    bpy.ops.object.modifier_apply(modifier=m.name)
    bpy.data.objects.remove(c)


def notches(o, n):
    rng = random.Random(31 * n + 5)
    # Two or three bites out of vertical edges (front ones shallow: the panel).
    for _ in range(rng.randint(2, 3)):
        sx = rng.choice((-1, 1))
        sy = 1 if rng.random() < 0.65 else -1
        z = rng.uniform(4, BODY_H - 3)
        k = rng.uniform(2.2, 3.0) if sy > 0 else rng.uniform(1.1, 1.5)
        boolean_notch(o, rng, (sx * (W / 2 + k * 0.22), sy * (D / 2 + k * 0.22), z), (k, k, rng.uniform(2.0, 4.0)),
                      (rng.uniform(-60, 60), rng.uniform(-60, 60), rng.uniform(0, 180)))
    # A rough chunk out of one bottom back corner.
    sx = rng.choice((-1, 1))
    boolean_notch(o, rng, (sx * W / 2, D / 2, 0.6), (3.0, 2.6, rng.uniform(3.0, 4.5)),
                  (rng.uniform(-25, 25), rng.uniform(-10, 10), 40 + rng.uniform(-10, 10)))


def tris(o):
    return sum(len(p.vertices) - 2 for p in o.data.polygons)


bpy.ops.wm.read_factory_settings(use_empty=True)
STRETCH_1 = 1.35  # about the others' stretch
probe = None
made = []
for n in range(1, 5):
    body = stone(n)
    notches(body, n)
    num = numeral(n)
    bpy.context.view_layer.objects.active = num
    num.select_set(True)
    bpy.ops.object.shade_auto_smooth(angle=math.radians(35))
    for m in list(num.modifiers):
        bpy.ops.object.modifier_apply(modifier=m.name)
    mat = bpy.data.materials.new(f"Stone{n}")
    mat.diffuse_color = (*COLOURS[n - 1], 1)
    for o in (body, num):
        o.data.materials.clear()
        o.data.materials.append(mat)
        if o is body:
            o.data.polygons.foreach_set("use_smooth", [False] * len(o.data.polygons))
        o.location.x = (n - 2.5) * 16
    made.append((n, body, num))
    print(f"MONOLITH {n}: body {tris(body)} tris, numeral {tris(num)} tris")

bpy.ops.wm.save_as_mainfile(filepath=f"{OUT}/onboarding-monoliths.blend")

scene = bpy.context.scene
scene.render.engine = "BLENDER_WORKBENCH"
sh = scene.display.shading
sh.light = "STUDIO"
sh.color_type = "MATERIAL"
sh.show_cavity = True
sh.cavity_type = "BOTH"
sh.show_shadows = True
sh.show_object_outline = False
sh.background_type = "VIEWPORT"
sh.background_color = (0.82, 0.83, 0.85)
scene.display.shadow_shift = 0.1

bpy.ops.mesh.primitive_plane_add(size=200, location=(0, 0, 0))
floor = bpy.context.object
fm = bpy.data.materials.new("Floor")
fm.diffuse_color = (0.8, 0.8, 0.8, 1)
floor.data.materials.append(fm)

bpy.ops.object.camera_add()
cam = bpy.context.object
scene.camera = cam


def shoot(path, loc, target, lens, res):
    scene.render.resolution_x, scene.render.resolution_y = res
    cam.location = loc
    cam.rotation_euler = (Vector(target) - Vector(loc)).to_track_quat("-Z", "Y").to_euler()
    cam.data.lens = lens
    scene.render.filepath = path
    bpy.ops.render.render(write_still=True)


shoot(f"{OUT}/preview_lineup.png", (-14, -78, 20), (0, 0, 13), 40, (1800, 1100))
shoot(f"{OUT}/preview_back.png", (20, 70, 24), (0, 0, 13), 40, (1800, 1100))
for n, body, num in made:
    x = (n - 2.5) * 16
    shoot(f"{OUT}/preview_{n}.png", (x - 9, -17, 31), (x, 0, 22), 45, (1000, 1000))
print("DONE")
