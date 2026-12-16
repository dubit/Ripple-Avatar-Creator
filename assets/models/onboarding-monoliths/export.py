# Export the onboarding monoliths as one GLB for Roblox.
# Run: blender -b onboarding-monoliths.blend -P export.py -- <out.glb>
# Names each mesh Monolith<N>Body / Monolith<N>Number (N from its x slot) so
# Studio can match them; no materials (Roblox colours and materials are set
# in Studio).
import bpy, sys

OUT = sys.argv[sys.argv.index("--") + 1]
for o in bpy.data.objects:
    if o.type != "MESH":
        continue
    n = round(o.location.x / 16 + 2.5)
    o.name = f"Monolith{n}" + ("Number" if "Numeral" in o.data.name or "Numeral" in o.name else "Body")
    o.data.name = o.name
    print("EXPORT", o.name, len(o.data.polygons), "faces", tuple(round(v, 2) for v in o.dimensions))
bpy.ops.export_scene.gltf(filepath=OUT, export_format="GLB", export_yup=True, export_apply=True,
                          export_materials="NONE", use_selection=False, export_cameras=False, export_lights=False)
