# Onboarding monoliths

Stone columns 1-4 with the number carved out of the top (Workspace.Monoliths:
Tasks, Invites, ShareLink, Points). No textures: Roblox materials and colours
are set in Studio.

- `monoliths.py` builds them in Blender (1 unit = 1 stud, front -Y, up +Z):
  `blender -b -P monoliths.py -- <outdir>` writes the .blend and previews.
- `export.py` writes the GLB Studio imports, naming each mesh
  `Monolith<N>Body` / `Monolith<N>Number`:
  `blender -b onboarding-monoliths.blend -P export.py -- <out.glb>`
- Uploaded as Model asset 91283399829222 (group 15288940).

Each monolith is a body 10 x 20.5 x 3 with the 7.5-tall number on top (28 in
all), front flat for the face. In Studio the stones sit 0.3 studs into the
ground (hiding the knocked bottom corners), and the model's old Slab stays as
its PrimaryPart, invisible and non-colliding, 10 x 20.2 x 3.04 from the ground
to the ledge over the body's front: the face's SurfaceGui and the prompt sit
on its front.
