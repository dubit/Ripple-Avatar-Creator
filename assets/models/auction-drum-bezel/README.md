# Auction drum bezel

A chunky rounded ring capping an auction drum's top edge, one mesh shared by
every drum (a MeshPart named `Bezel` in each Auction drum model; it doesn't
spin with the drum, it doesn't need to).

- `bezel.py` builds it and writes the .blend and GLB:
  `blender -b -P bezel.py -- <outdir>` (1 unit = 1 stud, origin at the drum's
  top centre; for 13-wide drums: inner radius 5.6, outer 7.2, 1.2 tall,
  corners rounded 0.45).
- Uploaded as Model asset 77860392554403 (group 15288940).

In Studio each drum's Base is Glass (Transparency 0.4) in a colour matching or
contrasting with its item, 9.5 tall from the ground (the extra height keeps
the bezel clear of the boards), and its Bezel sits on the top at 9.5, the
same hue darker, Glass, Transparency 0.15.
