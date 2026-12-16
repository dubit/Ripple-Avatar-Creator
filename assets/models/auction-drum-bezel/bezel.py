# Auction drum bezel: a chunky rounded ring that caps a drum's top edge.
# Run: blender -b -P bezel.py -- <outdir>
# Units: 1 unit = 1 stud, up +Z, origin at the drum's top centre. The drum is
# 13 across (radius 6.5); the ring wraps its rim: inner 5.6, outer 7.2, from
# 0.6 below the top to 0.6 above it, corners rounded 0.45.
import bpy, bmesh, math, sys

OUT = sys.argv[sys.argv.index("--") + 1]
R_IN, R_OUT = 5.6, 7.2
Z_LO, Z_HI = -0.6, 0.6
CORNER = 0.45
ARC = 10        # steps per rounded corner
AROUND = 160    # segments round the ring


def profile():
    pts = []
    # Rounded rectangle in (r, z), counter-clockwise from the outer bottom corner.
    corners = [
        (R_OUT - CORNER, Z_LO + CORNER, -90),  # outer bottom
        (R_OUT - CORNER, Z_HI - CORNER, 0),    # outer top
        (R_IN + CORNER, Z_HI - CORNER, 90),    # inner top
        (R_IN + CORNER, Z_LO + CORNER, 180),   # inner bottom
    ]
    for cr, cz, start in corners:
        for i in range(ARC + 1):
            a = math.radians(start + 90 * i / ARC)
            pts.append((cr + CORNER * math.cos(a), cz + CORNER * math.sin(a)))
    return pts


bpy.ops.wm.read_factory_settings(use_empty=True)
prof = profile()
bm = bmesh.new()
rings = []
for k in range(AROUND):
    t = 2 * math.pi * k / AROUND
    c, s = math.cos(t), math.sin(t)
    rings.append([bm.verts.new((r * c, r * s, z)) for r, z in prof])
n = len(prof)
for k in range(AROUND):
    a, b = rings[k], rings[(k + 1) % AROUND]
    for i in range(n):
        j = (i + 1) % n
        bm.faces.new((a[i], b[i], b[j], a[j]))
bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
mesh = bpy.data.meshes.new("DrumBezel")
bm.to_mesh(mesh)
bm.free()
obj = bpy.data.objects.new("DrumBezel", mesh)
bpy.context.collection.objects.link(obj)
mesh.polygons.foreach_set("use_smooth", [True] * len(mesh.polygons))
print("BEZEL", len(mesh.polygons) * 2, "tris", tuple(round(v, 2) for v in obj.dimensions))
bpy.ops.wm.save_as_mainfile(filepath=f"{OUT}/drum-bezel.blend")
bpy.ops.export_scene.gltf(filepath=f"{OUT}/drum-bezel.glb", export_format="GLB", export_yup=True,
                          export_materials="NONE", export_cameras=False, export_lights=False)
