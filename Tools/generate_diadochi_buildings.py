#!/usr/bin/env python3
"""Build the twelve Diadochi structures and their shared texture maps in Blender.

Run from the repository root with:
    blender --background --python Tools/generate_diadochi_buildings.py

The geometry is deliberately procedural and project-owned.  Each model is built
around a base-centred origin, normalized to the gameplay footprint, and exported
as a triangulated OBJ using the shared 4x4 material atlas.
"""

from __future__ import annotations

from array import array
from math import atan2, cos, pi, sin, sqrt
from pathlib import Path
import random

import bpy
from mathutils import Vector


ROOT = Path(__file__).resolve().parents[1]
TEXTURE_DIR = ROOT / "Sources/MiniRTS/Assets/Generated/Textures"
MODEL_DIR = ROOT / "Sources/MiniRTS/Assets/Generated/Models/Buildings"
ATLAS_PATH = TEXTURE_DIR / "diadochi-building-material-atlas-v2.png"
NORMAL_PATH = TEXTURE_DIR / "diadochi-building-normal-atlas-v2.png"
ORM_PATH = TEXTURE_DIR / "diadochi-building-orm-atlas-v2.png"
BLEND_PATH = MODEL_DIR / "diadochi-buildings-v2.blend"
PREVIEW_PATH = MODEL_DIR / "diadochi-buildings-contact-sheet.png"

ATLAS_CELLS = {
    "limestone": 0,
    "plaster": 1,
    "roof": 2,
    "frieze": 3,
    "dark_wood": 4,
    "crate_wood": 5,
    "rope": 6,
    "dirt": 7,
    "wheat": 8,
    "mine_rock": 9,
    "paving": 10,
    "bronze": 11,
    "blue_cloth": 12,
    "white_wool": 13,
    "cattle_hide": 14,
    "dock_wood": 15,
}

MATERIALS: dict[str, bpy.types.Material] = {}
ASSET_COLLECTIONS: dict[str, bpy.types.Collection] = {}
ASSET_ROOTS: dict[str, bpy.types.Object] = {}
ASSET_REPORT: dict[str, dict[str, object]] = {}
ASSET_SCENE: bpy.types.Scene | None = None


def reset_blender() -> None:
    """Remove the startup data so repeated headless runs are deterministic."""
    bpy.ops.wm.read_factory_settings(use_empty=True)
    for datablocks in (
        bpy.data.meshes,
        bpy.data.curves,
        bpy.data.materials,
        bpy.data.cameras,
        bpy.data.lights,
    ):
        for datablock in list(datablocks):
            datablocks.remove(datablock)


def save_float_image(path: Path, width: int, height: int, pixels: array) -> None:
    image = bpy.data.images.new(path.stem, width=width, height=height, alpha=True)
    image.colorspace_settings.name = "Non-Color"
    image.pixels.foreach_set(pixels)
    image.filepath_raw = str(path)
    image.file_format = "PNG"
    image.save()
    bpy.data.images.remove(image)


def derive_surface_maps(atlas_path: Path) -> None:
    """Create tile-safe tangent normals plus an RGB (AO, roughness, metal) atlas."""
    if not atlas_path.exists():
        raise FileNotFoundError(f"Missing material atlas: {atlas_path}")

    source = bpy.data.images.load(str(atlas_path), check_existing=False)
    source.colorspace_settings.name = "Non-Color"
    width, height = source.size
    if width % 4 or height % 4:
        raise ValueError(f"Atlas must divide into a 4x4 grid, got {width}x{height}")

    rgba = array("f", source.pixels[:])
    count = width * height
    luminance = array("f", [0.0]) * count
    for index in range(count):
        offset = index * 4
        luminance[index] = (
            rgba[offset] * 0.299
            + rgba[offset + 1] * 0.587
            + rgba[offset + 2] * 0.114
        )

    normal = array("f", [0.0]) * (count * 4)
    orm = array("f", [0.0]) * (count * 4)
    tile_w = width // 4
    tile_h = height // 4
    strengths = (2.2, 2.0, 3.8, 2.7, 3.0, 3.0, 4.4, 3.4,
                 5.5, 4.4, 2.8, 3.1, 2.0, 5.0, 4.2, 3.7)
    roughness = (0.78, 0.85, 0.70, 0.66, 0.77, 0.72, 0.88, 0.92,
                 0.84, 0.80, 0.75, 0.38, 0.67, 0.94, 0.83, 0.76)

    for y in range(height):
        tile_y = y // tile_h
        y0 = tile_y * tile_h
        y1 = min(height - 1, y0 + tile_h - 1)
        ym = max(y0, y - 1)
        yp = min(y1, y + 1)
        for x in range(width):
            tile_x = x // tile_w
            # Blender pixel rows start at the bottom, while atlas cells are named
            # row-major from the top.
            cell = min(15, (3 - tile_y) * 4 + tile_x)
            x0 = tile_x * tile_w
            x1 = min(width - 1, x0 + tile_w - 1)
            xm = max(x0, x - 1)
            xp = min(x1, x + 1)
            center = y * width + x
            dx = (luminance[y * width + xp] - luminance[y * width + xm]) * strengths[cell]
            dy = (luminance[yp * width + x] - luminance[ym * width + x]) * strengths[cell]
            inv_len = 1.0 / sqrt(dx * dx + dy * dy + 1.0)
            no = center * 4
            normal[no] = 0.5 - 0.5 * dx * inv_len
            normal[no + 1] = 0.5 - 0.5 * dy * inv_len
            normal[no + 2] = 0.5 + 0.5 * inv_len
            normal[no + 3] = 1.0

            r, g, b = rgba[no], rgba[no + 1], rgba[no + 2]
            local_average = (
                luminance[y * width + xm] + luminance[y * width + xp]
                + luminance[ym * width + x] + luminance[yp * width + x]
            ) * 0.25
            crevice = max(0.0, local_average - luminance[center])
            ao = max(0.58, min(1.0, 0.96 - crevice * 1.8))
            metal = 0.72 if cell == 11 else 0.0
            # Only the warm, saturated mineral seams in the mine cell become metal.
            if cell == 9 and r > 0.23 and r > b * 1.55 and g > b * 1.16:
                metal = min(0.82, (r - b) * 1.9)
            orm[no] = ao
            orm[no + 1] = roughness[cell]
            orm[no + 2] = metal
            orm[no + 3] = 1.0

    save_float_image(NORMAL_PATH, width, height, normal)
    save_float_image(ORM_PATH, width, height, orm)
    bpy.data.images.remove(source)
    print(f"SURFACE_MAPS {width}x{height} normal={NORMAL_PATH.name} orm={ORM_PATH.name}")


def load_atlas_images() -> tuple[bpy.types.Image, bpy.types.Image, bpy.types.Image]:
    color = bpy.data.images.load(str(ATLAS_PATH), check_existing=True)
    color.colorspace_settings.name = "sRGB"
    normal = bpy.data.images.load(str(NORMAL_PATH), check_existing=True)
    normal.colorspace_settings.name = "Non-Color"
    orm = bpy.data.images.load(str(ORM_PATH), check_existing=True)
    orm.colorspace_settings.name = "Non-Color"
    return color, normal, orm


def make_materials() -> None:
    color_image, normal_image, orm_image = load_atlas_images()
    for name, cell in ATLAS_CELLS.items():
        material = bpy.data.materials.new(f"diadochi_{name}")
        material.use_nodes = True
        material.diffuse_color = (0.7, 0.7, 0.7, 1.0)
        nodes = material.node_tree.nodes
        links = material.node_tree.links
        nodes.clear()
        output = nodes.new("ShaderNodeOutputMaterial")
        shader = nodes.new("ShaderNodeBsdfPrincipled")
        color = nodes.new("ShaderNodeTexImage")
        color.image = color_image
        color.interpolation = "Linear"
        normal_texture = nodes.new("ShaderNodeTexImage")
        normal_texture.image = normal_image
        normal_texture.interpolation = "Linear"
        normal_map = nodes.new("ShaderNodeNormalMap")
        normal_map.inputs["Strength"].default_value = 0.55
        orm_texture = nodes.new("ShaderNodeTexImage")
        orm_texture.image = orm_image
        orm_texture.interpolation = "Linear"
        separate = nodes.new("ShaderNodeSeparateColor")
        links.new(color.outputs["Color"], shader.inputs["Base Color"])
        links.new(normal_texture.outputs["Color"], normal_map.inputs["Color"])
        links.new(normal_map.outputs["Normal"], shader.inputs["Normal"])
        links.new(orm_texture.outputs["Color"], separate.inputs["Color"])
        links.new(separate.outputs["Green"], shader.inputs["Roughness"])
        links.new(separate.outputs["Blue"], shader.inputs["Metallic"])
        links.new(shader.outputs["BSDF"], output.inputs["Surface"])
        MATERIALS[name] = material
        material["atlas_cell"] = cell


def make_asset_collection(name: str) -> tuple[bpy.types.Collection, bpy.types.Object]:
    assert ASSET_SCENE is not None
    collection = bpy.data.collections.new(f"asset_{name}")
    ASSET_SCENE.collection.children.link(collection)
    root = bpy.data.objects.new(name, None)
    root.empty_display_type = "PLAIN_AXES"
    root.empty_display_size = 0.35
    collection.objects.link(root)
    ASSET_COLLECTIONS[name] = collection
    ASSET_ROOTS[name] = root
    return collection, root


def atlas_uv(cell: int, u: float, v: float) -> tuple[float, float]:
    col = cell % 4
    row_from_top = cell // 4
    # A three-percent local inset prevents normal filtering from reaching neighbours.
    inset = 0.03
    local_u = inset + max(0.0, min(1.0, u)) * (1.0 - inset * 2.0)
    local_v = inset + max(0.0, min(1.0, v)) * (1.0 - inset * 2.0)
    return ((col + local_u) * 0.25, (3 - row_from_top + local_v) * 0.25)


def project_uvs(mesh: bpy.types.Mesh, cell: int) -> None:
    uv_layer = mesh.uv_layers.new(name="AtlasUV")
    coords = [vertex.co for vertex in mesh.vertices]
    mins = Vector((min(v.x for v in coords), min(v.y for v in coords), min(v.z for v in coords)))
    maxs = Vector((max(v.x for v in coords), max(v.y for v in coords), max(v.z for v in coords)))
    spans = maxs - mins

    for polygon in mesh.polygons:
        nx, ny, nz = abs(polygon.normal.x), abs(polygon.normal.y), abs(polygon.normal.z)
        for loop_index in polygon.loop_indices:
            co = mesh.vertices[mesh.loops[loop_index].vertex_index].co
            if nz >= nx and nz >= ny:
                u = (co.x - mins.x) / max(spans.x, 1e-5)
                v = (co.y - mins.y) / max(spans.y, 1e-5)
            elif ny >= nx:
                u = (co.x - mins.x) / max(spans.x, 1e-5)
                v = (co.z - mins.z) / max(spans.z, 1e-5)
            else:
                u = (co.y - mins.y) / max(spans.y, 1e-5)
                v = (co.z - mins.z) / max(spans.z, 1e-5)
            uv_layer.data[loop_index].uv = atlas_uv(cell, u, v)


def mesh_object(
    collection: bpy.types.Collection,
    root: bpy.types.Object,
    name: str,
    vertices: list[tuple[float, float, float]],
    faces: list[tuple[int, ...]],
    material: str,
    location: tuple[float, float, float] = (0.0, 0.0, 0.0),
    rotation: tuple[float, float, float] | None = None,
    quaternion=None,
    smooth: bool = False,
) -> bpy.types.Object:
    mesh = bpy.data.meshes.new(f"{name}_mesh")
    mesh.from_pydata(vertices, [], faces)
    mesh.materials.append(MATERIALS[material])
    mesh.update(calc_edges=True)
    project_uvs(mesh, ATLAS_CELLS[material])
    obj = bpy.data.objects.new(name, mesh)
    collection.objects.link(obj)
    obj.parent = root
    obj.location = location
    if quaternion is not None:
        obj.rotation_mode = "QUATERNION"
        obj.rotation_quaternion = quaternion
    elif rotation is not None:
        obj.rotation_euler = rotation
    if smooth:
        for polygon in mesh.polygons:
            polygon.use_smooth = True
    return obj


def cube(
    collection, root, name, size, location, material, rotation=None
) -> bpy.types.Object:
    x, y, z = (component * 0.5 for component in size)
    vertices = [
        (-x, -y, -z), (x, -y, -z), (x, y, -z), (-x, y, -z),
        (-x, -y, z), (x, -y, z), (x, y, z), (-x, y, z),
    ]
    faces = [
        (0, 3, 2, 1), (4, 5, 6, 7), (0, 1, 5, 4),
        (1, 2, 6, 5), (2, 3, 7, 6), (3, 0, 4, 7),
    ]
    return mesh_object(collection, root, name, vertices, faces, material, location, rotation)


def cylinder(
    collection, root, name, radius, depth, location, material,
    segments=10, rotation=None, smooth=True
) -> bpy.types.Object:
    vertices: list[tuple[float, float, float]] = []
    for z in (-depth * 0.5, depth * 0.5):
        for step in range(segments):
            angle = 2.0 * pi * step / segments
            vertices.append((radius * cos(angle), radius * sin(angle), z))
    faces: list[tuple[int, ...]] = []
    for step in range(segments):
        nxt = (step + 1) % segments
        faces.append((step, nxt, segments + nxt, segments + step))
    faces.append(tuple(reversed(range(segments))))
    faces.append(tuple(range(segments, segments * 2)))
    return mesh_object(
        collection, root, name, vertices, faces, material, location,
        rotation=rotation, smooth=smooth,
    )


def cone(
    collection, root, name, radius, depth, location, material,
    segments=9, rotation=None
) -> bpy.types.Object:
    vertices = []
    for step in range(segments):
        angle = 2.0 * pi * step / segments
        vertices.append((radius * cos(angle), radius * sin(angle), -depth * 0.5))
    vertices.append((0.0, 0.0, depth * 0.5))
    tip = len(vertices) - 1
    faces = [tuple(reversed(range(segments)))]
    for step in range(segments):
        faces.append((step, (step + 1) % segments, tip))
    return mesh_object(collection, root, name, vertices, faces, material, location, rotation)


def sphere(
    collection, root, name, scale, location, material,
    segments=10, rings=6, rotation=None, jitter=0.0, seed=0
) -> bpy.types.Object:
    rng = random.Random(seed)
    vertices: list[tuple[float, float, float]] = [(0.0, 0.0, scale[2])]
    for ring in range(1, rings):
        phi = pi * ring / rings
        for segment in range(segments):
            theta = 2.0 * pi * segment / segments
            radial = 1.0 + rng.uniform(-jitter, jitter)
            vertices.append((
                scale[0] * sin(phi) * cos(theta) * radial,
                scale[1] * sin(phi) * sin(theta) * radial,
                scale[2] * cos(phi) * radial,
            ))
    vertices.append((0.0, 0.0, -scale[2]))
    bottom = len(vertices) - 1
    faces: list[tuple[int, ...]] = []
    for segment in range(segments):
        faces.append((0, 1 + segment, 1 + (segment + 1) % segments))
    for ring in range(rings - 2):
        first = 1 + ring * segments
        next_first = first + segments
        for segment in range(segments):
            nxt = (segment + 1) % segments
            faces.append((first + segment, next_first + segment, next_first + nxt, first + nxt))
    last_ring = 1 + (rings - 2) * segments
    for segment in range(segments):
        nxt = (segment + 1) % segments
        faces.append((last_ring + segment, bottom, last_ring + nxt))
    return mesh_object(
        collection, root, name, vertices, faces, material, location,
        rotation=rotation, smooth=jitter == 0.0,
    )


def beam_between(
    collection, root, name, start, end, width, material, round_beam=False
) -> bpy.types.Object:
    a, b = Vector(start), Vector(end)
    direction = b - a
    midpoint = (a + b) * 0.5
    quaternion = direction.to_track_quat("Z", "Y")
    if round_beam:
        obj = cylinder(
            collection, root, name, width * 0.5, direction.length,
            tuple(midpoint), material, segments=8,
        )
        obj.rotation_mode = "QUATERNION"
        obj.rotation_quaternion = quaternion
        return obj
    vertices_obj = cube(
        collection, root, name, (width, width, direction.length),
        tuple(midpoint), material,
    )
    vertices_obj.rotation_mode = "QUATERNION"
    vertices_obj.rotation_quaternion = quaternion
    return vertices_obj


def tile_roof(
    collection, root, prefix, length, width, eave_z, ridge_z, material="roof",
    x_offset=0.0, y_offset=0.0, ridges=9
) -> None:
    rise = ridge_z - eave_z
    half_width = width * 0.5
    slope = sqrt(half_width * half_width + rise * rise)
    angle = atan2(rise, half_width)
    for side in (-1, 1):
        cube(
            collection, root, f"{prefix}_roof_{side:+d}",
            (length + 0.18, slope + 0.13, 0.10),
            (x_offset, y_offset + side * width * 0.25, (eave_z + ridge_z) * 0.5),
            material,
            rotation=(-side * angle, 0.0, 0.0),
        )
    cylinder(
        collection, root, f"{prefix}_ridge", 0.075, length + 0.24,
        (x_offset, y_offset, ridge_z + 0.04), material,
        segments=8, rotation=(0.0, pi * 0.5, 0.0),
    )
    for row in range(ridges):
        x = x_offset - length * 0.48 + length * 0.96 * row / max(1, ridges - 1)
        for side in (-1, 1):
            beam_between(
                collection, root, f"{prefix}_tile_ridge_{row}_{side}",
                (x, y_offset + side * 0.02, ridge_z + 0.075),
                (x, y_offset + side * (half_width + 0.04), eave_z + 0.075),
                0.045, material, round_beam=True,
            )


def column(collection, root, prefix, location, height=1.45, radius=0.105) -> None:
    x, y, z = location
    cylinder(collection, root, f"{prefix}_shaft", radius, height, (x, y, z + height * 0.5), "limestone", 10)
    cylinder(collection, root, f"{prefix}_blue_band", radius * 1.08, 0.09, (x, y, z + 0.26), "frieze", 10)
    cylinder(collection, root, f"{prefix}_base", radius * 1.35, 0.09, (x, y, z + 0.045), "limestone", 10)
    cube(collection, root, f"{prefix}_capital", (radius * 2.8, radius * 2.8, 0.11), (x, y, z + height + 0.035), "limestone")


def frieze_band(collection, root, prefix, length, y, z, depth=0.11) -> None:
    cube(collection, root, f"{prefix}_frieze", (length, depth, 0.17), (0.0, y, z), "frieze")


def door(collection, root, prefix, x, y, z, width=0.58, height=0.92, facing="front") -> None:
    rotation = None if facing == "front" else (0.0, 0.0, pi * 0.5)
    size = (width, 0.055, height) if facing == "front" else (0.055, width, height)
    cube(collection, root, f"{prefix}_door", size, (x, y, z + height * 0.5), "dark_wood", rotation)
    # Crossbars make the door legible at game-camera distance.
    if facing == "front":
        cube(collection, root, f"{prefix}_lintel", (width + 0.14, 0.09, 0.10), (x, y - 0.015, z + height + 0.04), "limestone")
        cylinder(collection, root, f"{prefix}_handle", 0.025, 0.06, (x + width * 0.27, y - 0.06, z + height * 0.52), "bronze", 8, rotation=(pi * 0.5, 0.0, 0.0))


def window(collection, root, prefix, x, y, z, width=0.38, height=0.45, side=False) -> None:
    size = (width, 0.045, height) if not side else (0.045, width, height)
    cube(collection, root, f"{prefix}_dark", size, (x, y, z), "dark_wood")
    if not side:
        cube(collection, root, f"{prefix}_sill", (width + 0.09, 0.07, 0.06), (x, y - 0.01, z - height * 0.53), "limestone")


def shield(collection, root, prefix, location, radius=0.24) -> None:
    x, y, z = location
    cylinder(collection, root, f"{prefix}_rim", radius, 0.07, (x, y, z), "bronze", 16, rotation=(pi * 0.5, 0.0, 0.0))
    cylinder(collection, root, f"{prefix}_face", radius * 0.79, 0.076, (x, y - 0.01, z), "blue_cloth", 16, rotation=(pi * 0.5, 0.0, 0.0))
    cylinder(collection, root, f"{prefix}_boss", radius * 0.18, 0.09, (x, y - 0.035, z), "bronze", 12, rotation=(pi * 0.5, 0.0, 0.0))


def amphora(collection, root, prefix, location, scale=1.0) -> None:
    x, y, z = location
    sphere(collection, root, f"{prefix}_body", (0.16 * scale, 0.16 * scale, 0.25 * scale), (x, y, z + 0.26 * scale), "roof", 10, 6)
    cylinder(collection, root, f"{prefix}_neck", 0.065 * scale, 0.16 * scale, (x, y, z + 0.49 * scale), "roof", 10)
    cylinder(collection, root, f"{prefix}_lip", 0.09 * scale, 0.045 * scale, (x, y, z + 0.59 * scale), "roof", 10)
    for side in (-1, 1):
        beam_between(
            collection, root, f"{prefix}_handle_{side}",
            (x + side * 0.065 * scale, y, z + 0.48 * scale),
            (x + side * 0.16 * scale, y, z + 0.34 * scale),
            0.035 * scale, "roof", round_beam=True,
        )


def crate(collection, root, prefix, location, size=(0.5, 0.5, 0.45)) -> None:
    x, y, z = location
    cube(collection, root, f"{prefix}_box", size, (x, y, z + size[2] * 0.5), "crate_wood")
    cube(collection, root, f"{prefix}_brace_a", (size[0] * 0.08, size[1] + 0.02, size[2] * 1.02), (x - size[0] * 0.34, y, z + size[2] * 0.5), "dark_wood")
    cube(collection, root, f"{prefix}_brace_b", (size[0] * 0.08, size[1] + 0.02, size[2] * 1.02), (x + size[0] * 0.34, y, z + size[2] * 0.5), "dark_wood")


def barrel(collection, root, prefix, location, radius=0.19, height=0.45) -> None:
    x, y, z = location
    cylinder(collection, root, f"{prefix}_body", radius, height, (x, y, z + height * 0.5), "dark_wood", 12)
    for fraction in (0.16, 0.84):
        cylinder(collection, root, f"{prefix}_band_{fraction}", radius * 1.035, 0.035, (x, y, z + height * fraction), "bronze", 12)


def post_with_point(collection, root, prefix, x, y, base, height, radius=0.10, material="dark_wood") -> None:
    cylinder(collection, root, f"{prefix}_post", radius, height, (x, y, base + height * 0.5), material, 8, smooth=False)
    cone(collection, root, f"{prefix}_point", radius * 1.08, radius * 2.3, (x, y, base + height + radius * 1.1), material, 8)


def build_oikos() -> None:
    collection, root = make_asset_collection("oikos")
    cube(collection, root, "oikos_paved_base", (3.95, 3.35, 0.16), (0.0, 0.0, 0.08), "paving")
    cube(collection, root, "oikos_main_house", (2.74, 2.35, 1.42), (-0.25, 0.18, 0.87), "plaster")
    cube(collection, root, "oikos_main_foot", (2.84, 2.46, 0.23), (-0.25, 0.18, 0.275), "limestone")
    cube(collection, root, "oikos_side_wing", (1.48, 2.05, 1.23), (1.23, 0.35, 0.775), "plaster")
    cube(collection, root, "oikos_side_wing_foot", (1.58, 2.16, 0.22), (1.23, 0.35, 0.27), "limestone")
    cube(collection, root, "oikos_main_frieze", (2.83, 0.11, 0.17), (-0.25, -1.025, 1.52), "frieze")
    cube(collection, root, "oikos_wing_frieze", (1.48, 0.11, 0.15), (1.23, -0.68, 1.34), "frieze")
    cube(collection, root, "oikos_side_frieze", (0.12, 2.04, 0.15), (1.98, 0.35, 1.34), "frieze")
    door(collection, root, "oikos_main", -0.57, -1.025, 0.16, 0.64, 1.03)
    window(collection, root, "oikos_window_a", 0.54, -1.026, 0.98, 0.38, 0.45)
    window(collection, root, "oikos_window_wing", 1.35, -0.681, 0.91, 0.36, 0.42)
    window(collection, root, "oikos_window_side", 1.985, 0.42, 0.91, 0.36, 0.42, side=True)
    for index, x in enumerate((-1.28, 0.10)):
        column(collection, root, f"oikos_column_{index}", (x, -1.32, 0.16), 1.33, 0.105)
    cube(collection, root, "oikos_porch_beam", (1.75, 0.19, 0.17), (-0.59, -1.31, 1.51), "limestone")
    tile_roof(collection, root, "oikos_main", 3.05, 2.84, 1.62, 2.22, x_offset=-0.25, ridges=9)
    tile_roof(collection, root, "oikos_wing", 1.70, 2.38, 1.43, 1.88, x_offset=1.24, y_offset=0.35, ridges=6)
    for step, (width, y, height) in enumerate(((1.15, -1.63, 0.12), (0.90, -1.75, 0.08), (0.66, -1.84, 0.055))):
        cube(collection, root, f"oikos_step_{step}", (width, 0.26, height), (-0.58, y, height * 0.5), "limestone")
    amphora(collection, root, "oikos_amphora_left", (-1.66, -1.33, 0.16), 0.74)
    amphora(collection, root, "oikos_amphora_right", (1.64, -1.30, 0.16), 0.66)


def build_stratopedon() -> None:
    collection, root = make_asset_collection("stratopedon")
    cube(collection, root, "stratopedon_base", (4.25, 3.10, 0.16), (0.0, 0.0, 0.08), "paving")
    cube(collection, root, "stratopedon_body", (3.86, 2.13, 1.33), (0.0, 0.32, 0.825), "plaster")
    cube(collection, root, "stratopedon_stone_foot", (3.96, 2.24, 0.22), (0.0, 0.32, 0.27), "limestone")
    frieze_band(collection, root, "stratopedon_front", 3.96, -0.76, 1.43)
    tile_roof(collection, root, "stratopedon", 4.18, 2.62, 1.57, 2.08, ridges=13)
    column_xs = (-1.68, -1.02, -0.34, 0.34, 1.02, 1.68)
    for index, x in enumerate(column_xs):
        column(collection, root, f"stratopedon_column_{index}", (x, -1.12, 0.16), 1.28, 0.09)
    cube(collection, root, "stratopedon_architrave", (3.72, 0.18, 0.17), (0.0, -1.12, 1.48), "limestone")
    for index, x in enumerate((-1.36, -0.67, 0.0, 0.67, 1.36)):
        shield(collection, root, f"stratopedon_shield_{index}", (x, -1.255, 0.64), 0.245)
    window(collection, root, "stratopedon_side_window", 1.935, 0.48, 0.92, 0.40, 0.44, side=True)
    cube(collection, root, "stratopedon_banner", (0.035, 0.62, 0.72), (1.98, 0.82, 1.05), "blue_cloth")
    cylinder(collection, root, "stratopedon_banner_rod", 0.025, 0.79, (2.01, 0.82, 1.46), "bronze", 8, rotation=(pi * 0.5, 0.0, 0.0))


def build_pyrgos() -> None:
    collection, root = make_asset_collection("pyrgos")
    cube(collection, root, "pyrgos_base", (3.05, 3.05, 0.18), (0.0, 0.0, 0.09), "paving")
    cube(collection, root, "pyrgos_plinth", (2.55, 2.55, 0.34), (0.0, 0.0, 0.35), "limestone")
    cube(collection, root, "pyrgos_tower", (2.16, 2.16, 2.15), (0.0, 0.0, 1.50), "limestone")
    cube(collection, root, "pyrgos_lower_blue", (2.25, 2.25, 0.20), (0.0, 0.0, 0.62), "frieze")
    cube(collection, root, "pyrgos_upper_blue", (2.28, 2.28, 0.16), (0.0, 0.0, 2.35), "frieze")
    cube(collection, root, "pyrgos_cornice_low", (2.40, 2.40, 0.12), (0.0, 0.0, 2.23), "limestone")
    cube(collection, root, "pyrgos_cornice_high", (2.48, 2.48, 0.15), (0.0, 0.0, 2.50), "limestone")
    door(collection, root, "pyrgos_main", 0.0, -1.095, 0.18, 0.63, 0.88)
    window(collection, root, "pyrgos_window_front", 0.0, -1.095, 1.70, 0.28, 0.42)
    window(collection, root, "pyrgos_window_side", 1.095, 0.17, 1.63, 0.28, 0.40, side=True)
    # Twelve battlements and four taller corner caps reproduce the icon silhouette.
    battlement_z = 2.78
    positions = []
    for x in (-0.88, 0.0, 0.88):
        positions.extend(((x, -1.02), (x, 1.02)))
    for y in (-0.35, 0.35):
        positions.extend(((-1.02, y), (1.02, y)))
    for index, (x, y) in enumerate(positions):
        cube(collection, root, f"pyrgos_battlement_{index}", (0.38, 0.38, 0.47), (x, y, battlement_z), "limestone")
    for index, (x, y) in enumerate(((-1.03, -1.03), (1.03, -1.03), (-1.03, 1.03), (1.03, 1.03))):
        cube(collection, root, f"pyrgos_corner_cap_{index}", (0.45, 0.45, 0.55), (x, y, 2.82), "limestone")


def wheat_plant(collection, root, prefix, x, y, z, height, lean=0.0) -> None:
    top = (x + lean, y, z + height)
    beam_between(collection, root, f"{prefix}_stalk", (x, y, z), top, 0.025, "wheat", round_beam=True)
    sphere(collection, root, f"{prefix}_head", (0.055, 0.045, 0.15), (top[0], top[1], top[2] + 0.09), "wheat", 6, 4)
    beam_between(
        collection, root, f"{prefix}_leaf",
        (x, y, z + height * 0.45),
        (x + 0.11 * (-1 if lean > 0 else 1), y + 0.015, z + height * 0.65),
        0.018, "wheat",
    )


def build_campo() -> None:
    collection, root = make_asset_collection("campo")
    cube(collection, root, "campo_paved_edge", (4.28, 3.72, 0.15), (0.0, 0.0, 0.075), "paving")
    cube(collection, root, "campo_soil", (3.86, 3.32, 0.10), (0.0, 0.0, 0.16), "dirt")
    rng = random.Random(4208)
    for row in range(8):
        y = -1.32 + row * 0.38
        for col in range(11):
            x = -1.62 + col * 0.325 + rng.uniform(-0.035, 0.035)
            wheat_plant(
                collection, root, f"campo_wheat_{row}_{col}", x, y,
                0.21, rng.uniform(0.72, 1.08), rng.uniform(-0.075, 0.075),
            )
    # Low split-rail fence, with the front-left opening seen in the reference.
    post_positions = [
        (-1.88, -1.55), (-0.70, -1.55), (0.55, -1.55), (1.88, -1.55),
        (-1.88, 1.55), (-0.63, 1.55), (0.63, 1.55), (1.88, 1.55),
        (-1.88, -0.50), (-1.88, 0.50), (1.88, -0.50), (1.88, 0.50),
    ]
    for index, (x, y) in enumerate(post_positions):
        post_with_point(collection, root, f"campo_fence_{index}", x, y, 0.17, 0.65, 0.065, "crate_wood")
    fence_segments = [
        ((-1.88, -1.55), (-0.70, -1.55)), ((0.55, -1.55), (1.88, -1.55)),
        ((-1.88, 1.55), (-0.63, 1.55)), ((-0.63, 1.55), (0.63, 1.55)), ((0.63, 1.55), (1.88, 1.55)),
        ((-1.88, -1.55), (-1.88, -0.50)), ((-1.88, -0.50), (-1.88, 0.50)), ((-1.88, 0.50), (-1.88, 1.55)),
        ((1.88, -1.55), (1.88, -0.50)), ((1.88, -0.50), (1.88, 0.50)), ((1.88, 0.50), (1.88, 1.55)),
    ]
    for index, (start_xy, end_xy) in enumerate(fence_segments):
        for rail_z in (0.38, 0.64):
            beam_between(
                collection, root, f"campo_rail_{index}_{rail_z}",
                (start_xy[0], start_xy[1], rail_z), (end_xy[0], end_xy[1], rail_z),
                0.06, "crate_wood", round_beam=True,
            )


def cattle(collection, root, prefix, location, facing=1, scale_factor=1.0) -> None:
    x, y, z = location
    body_x = x - 0.08 * facing
    sphere(collection, root, f"{prefix}_body", (0.55 * scale_factor, 0.25 * scale_factor, 0.31 * scale_factor), (body_x, y, z + 0.66 * scale_factor), "cattle_hide", 10, 6)
    sphere(collection, root, f"{prefix}_neck", (0.25 * scale_factor, 0.22 * scale_factor, 0.30 * scale_factor), (x + 0.38 * facing * scale_factor, y, z + 0.70 * scale_factor), "cattle_hide", 8, 5)
    sphere(collection, root, f"{prefix}_head", (0.28 * scale_factor, 0.20 * scale_factor, 0.22 * scale_factor), (x + 0.63 * facing * scale_factor, y, z + 0.78 * scale_factor), "cattle_hide", 8, 5)
    sphere(collection, root, f"{prefix}_muzzle", (0.17 * scale_factor, 0.19 * scale_factor, 0.12 * scale_factor), (x + 0.82 * facing * scale_factor, y, z + 0.71 * scale_factor), "plaster", 8, 4)
    for leg_index, (dx, dy) in enumerate(((-0.38, -0.16), (-0.38, 0.16), (0.30, -0.16), (0.30, 0.16))):
        cylinder(collection, root, f"{prefix}_leg_{leg_index}", 0.045 * scale_factor, 0.46 * scale_factor, (body_x + dx * scale_factor, y + dy * scale_factor, z + 0.30 * scale_factor), "cattle_hide", 7)
        cube(collection, root, f"{prefix}_hoof_{leg_index}", (0.10, 0.08, 0.06), (body_x + dx * scale_factor + 0.025 * facing, y + dy * scale_factor, z + 0.06), "dark_wood")
    for horn_index, side in enumerate((-1, 1)):
        horn = cone(collection, root, f"{prefix}_horn_{horn_index}", 0.055 * scale_factor, 0.24 * scale_factor, (x + 0.66 * facing * scale_factor, y + side * 0.19 * scale_factor, z + 1.00 * scale_factor), "limestone", 7)
        horn.rotation_euler = (side * 0.65, 0.35 * facing, 0.0)
    beam_between(collection, root, f"{prefix}_tail", (body_x - 0.5 * facing * scale_factor, y, z + 0.76 * scale_factor), (body_x - 0.68 * facing * scale_factor, y, z + 0.42 * scale_factor), 0.035, "cattle_hide", round_beam=True)


def sheep(collection, root, prefix, location, facing=1, scale_factor=1.0) -> None:
    x, y, z = location
    sphere(collection, root, f"{prefix}_wool", (0.38 * scale_factor, 0.24 * scale_factor, 0.28 * scale_factor), (x, y, z + 0.50 * scale_factor), "white_wool", 9, 6, jitter=0.08, seed=sum(ord(c) for c in prefix))
    sphere(collection, root, f"{prefix}_head", (0.18 * scale_factor, 0.14 * scale_factor, 0.20 * scale_factor), (x + 0.38 * facing * scale_factor, y, z + 0.53 * scale_factor), "dark_wood", 8, 5)
    for leg_index, (dx, dy) in enumerate(((-0.22, -0.13), (-0.22, 0.13), (0.22, -0.13), (0.22, 0.13))):
        cylinder(collection, root, f"{prefix}_leg_{leg_index}", 0.032 * scale_factor, 0.30 * scale_factor, (x + dx * scale_factor, y + dy * scale_factor, z + 0.18 * scale_factor), "dark_wood", 7)
    for ear_index, side in enumerate((-1, 1)):
        ear = cone(collection, root, f"{prefix}_ear_{ear_index}", 0.045 * scale_factor, 0.16 * scale_factor, (x + 0.37 * facing * scale_factor, y + side * 0.12 * scale_factor, z + 0.69 * scale_factor), "dark_wood", 6)
        ear.rotation_euler = (side * 0.9, facing * 0.55, 0.0)


def build_allevamento() -> None:
    collection, root = make_asset_collection("allevamento")
    cube(collection, root, "allevamento_base", (4.28, 3.86, 0.16), (0.0, 0.0, 0.08), "dirt")
    posts = [
        (-1.92, -1.68), (-0.65, -1.68), (0.65, -1.68), (1.92, -1.68),
        (-1.92, 1.68), (-0.65, 1.68), (0.65, 1.68), (1.92, 1.68),
        (-1.92, -0.56), (-1.92, 0.56), (1.92, -0.56), (1.92, 0.56),
    ]
    for index, (x, y) in enumerate(posts):
        post_with_point(collection, root, f"allevamento_post_{index}", x, y, 0.15, 0.96, 0.085, "dark_wood")
        cylinder(collection, root, f"allevamento_rope_{index}", 0.10, 0.12, (x, y, 0.75), "rope", 8)
    side_segments = [
        ((-1.92, -1.68), (-0.65, -1.68)), ((0.65, -1.68), (1.92, -1.68)),
        ((-1.92, 1.68), (-0.65, 1.68)), ((-0.65, 1.68), (0.65, 1.68)), ((0.65, 1.68), (1.92, 1.68)),
        ((-1.92, -1.68), (-1.92, -0.56)), ((-1.92, -0.56), (-1.92, 0.56)), ((-1.92, 0.56), (-1.92, 1.68)),
        ((1.92, -1.68), (1.92, -0.56)), ((1.92, -0.56), (1.92, 0.56)), ((1.92, 0.56), (1.92, 1.68)),
    ]
    for segment_index, (start_xy, end_xy) in enumerate(side_segments):
        for level, z in enumerate((0.46, 0.80)):
            beam_between(collection, root, f"allevamento_rail_{segment_index}_{level}", (start_xy[0], start_xy[1], z), (end_xy[0], end_xy[1], z), 0.085, "crate_wood")
    # Cross-braced gate at the front opening.
    beam_between(collection, root, "allevamento_gate_top", (-0.62, -1.70, 0.83), (0.62, -1.70, 0.83), 0.075, "crate_wood")
    beam_between(collection, root, "allevamento_gate_bottom", (-0.62, -1.70, 0.38), (0.62, -1.70, 0.38), 0.075, "crate_wood")
    beam_between(collection, root, "allevamento_gate_cross_a", (-0.56, -1.70, 0.35), (0.56, -1.70, 0.86), 0.07, "crate_wood")
    cattle(collection, root, "allevamento_cow_a", (-0.65, 0.56, 0.15), facing=1, scale_factor=0.90)
    cattle(collection, root, "allevamento_cow_b", (0.75, 1.00, 0.15), facing=-1, scale_factor=0.82)
    sheep(collection, root, "allevamento_sheep_a", (-1.05, -0.45, 0.15), facing=1, scale_factor=0.90)
    sheep(collection, root, "allevamento_sheep_b", (0.35, -0.47, 0.15), facing=-1, scale_factor=0.88)
    sheep(collection, root, "allevamento_sheep_c", (1.12, 0.10, 0.15), facing=-1, scale_factor=0.78)
    cube(collection, root, "allevamento_trough", (1.12, 0.38, 0.24), (1.12, -1.22, 0.28), "crate_wood")
    cube(collection, root, "allevamento_trough_inner", (0.91, 0.22, 0.08), (1.12, -1.22, 0.43), "dirt")


def build_palizzata() -> None:
    collection, root = make_asset_collection("palizzata")
    cube(collection, root, "palizzata_ground", (4.25, 4.10, 0.13), (0.0, 0.0, 0.065), "dirt")
    rng = random.Random(617)
    log_positions: list[tuple[float, float]] = []
    for step in range(13):
        value = -1.78 + step * (3.56 / 12.0)
        log_positions.extend(((-1.82, value), (1.82, value), (value, 1.82)))
        if abs(value) > 0.66:
            log_positions.append((value, -1.82))
    for index, (x, y) in enumerate(log_positions):
        height = rng.uniform(1.55, 1.90)
        radius = rng.uniform(0.105, 0.13)
        post_with_point(collection, root, f"palizzata_log_{index}", x, y, 0.13, height, radius, "dark_wood")
        for band_index, band_z in enumerate((0.61, 1.17)):
            cylinder(collection, root, f"palizzata_band_{index}_{band_index}", radius * 1.08, 0.075, (x, y, band_z), "rope", 8)
    # Heavy lintel and two inward-facing cross-braced timber gates.
    cube(collection, root, "palizzata_gate_lintel", (1.58, 0.22, 0.23), (0.0, -1.84, 1.63), "dark_wood")
    for side in (-1, 1):
        x = side * 0.34
        cube(collection, root, f"palizzata_gate_leaf_{side}", (0.65, 0.16, 1.22), (x, -1.86, 0.75), "crate_wood")
        beam_between(
            collection, root, f"palizzata_gate_brace_{side}",
            (x - side * 0.27, -1.96, 0.22), (x + side * 0.27, -1.96, 1.29),
            0.085, "dark_wood",
        )
    for corner, (x, y) in enumerate(((-1.82, -1.82), (1.82, -1.82), (-1.82, 1.82), (1.82, 1.82))):
        post_with_point(collection, root, f"palizzata_corner_{corner}", x, y, 0.13, 2.02, 0.16, "dark_wood")


def build_mura() -> None:
    collection, root = make_asset_collection("mura")
    cube(collection, root, "mura_base", (4.32, 1.65, 0.17), (0.0, 0.0, 0.085), "paving")
    # Offset masonry blocks keep the silhouette crisp without relying on a flat wall box.
    course_height = 0.285
    for course in range(5):
        z = 0.18 + course_height * (course + 0.5)
        count = 8 if course % 2 == 0 else 9
        block_width = 3.22 / count
        start = -1.61 + block_width * 0.5
        for block in range(count):
            x = start + block * block_width
            cube(
                collection, root, f"mura_block_{course}_{block}",
                (block_width - 0.018, 0.78, course_height - 0.018),
                (x, 0.0, z), "limestone",
            )
    cube(collection, root, "mura_blue_band", (3.26, 0.84, 0.16), (0.0, 0.0, 0.48), "frieze")
    for side in (-1, 1):
        tower_x = side * 1.81
        cube(collection, root, f"mura_tower_{side}", (0.74, 1.18, 1.86), (tower_x, 0.0, 1.11), "limestone")
        cube(collection, root, f"mura_tower_blue_{side}", (0.78, 1.22, 0.15), (tower_x, 0.0, 0.48), "frieze")
        cube(collection, root, f"mura_tower_cap_{side}", (0.84, 1.28, 0.14), (tower_x, 0.0, 2.07), "limestone")
        for y in (-0.47, 0.47):
            cube(collection, root, f"mura_tower_merlon_{side}_{y}", (0.30, 0.30, 0.38), (tower_x, y, 2.30), "limestone")
        for xoff in (-0.24, 0.24):
            cube(collection, root, f"mura_tower_side_merlon_{side}_{xoff}", (0.27, 0.30, 0.38), (tower_x + xoff, 0.0, 2.30), "limestone")
    for index, x in enumerate((-1.40, -0.85, -0.28, 0.28, 0.85, 1.40)):
        cube(collection, root, f"mura_merlon_{index}", (0.32, 0.48, 0.38), (x, 0.0, 1.82), "limestone")


def build_palizzata_segment() -> None:
    """Straight tileable defensive stake line without gate or corner accents."""
    collection, root = make_asset_collection("palizzata-segment")
    cube(
        collection, root, "palizzata_segment_ground",
        (4.20, 0.70, 0.10), (0.0, 0.0, 0.05), "dirt",
    )
    rng = random.Random(7813)
    stake_count = 15
    for index in range(stake_count):
        x = -1.96 + index * (3.92 / (stake_count - 1))
        height = rng.uniform(1.60, 1.83)
        radius = rng.uniform(0.105, 0.116)
        post_with_point(
            collection, root, f"palizzata_segment_stake_{index}",
            x, 0.0, 0.10, height, radius, "dark_wood",
        )
        for band_index, band_z in enumerate((0.62, 1.16)):
            cylinder(
                collection, root, f"palizzata_segment_rope_{index}_{band_index}",
                radius * 1.08, 0.075, (x, 0.0, band_z), "rope", 8,
            )
    for rail_index, rail_z in enumerate((0.58, 1.10)):
        beam_between(
            collection, root, f"palizzata_segment_rail_{rail_index}",
            (-2.02, 0.13, rail_z), (2.02, 0.13, rail_z),
            0.11, "crate_wood",
        )


def build_mura_segment() -> None:
    """Straight tileable masonry curtain without the primary asset's towers."""
    collection, root = make_asset_collection("mura-segment")
    cube(
        collection, root, "mura_segment_base",
        (4.20, 1.10, 0.14), (0.0, 0.0, 0.07), "paving",
    )
    course_height = 0.285
    wall_length = 4.08
    for course in range(5):
        count = 10 if course % 2 == 0 else 11
        block_width = wall_length / count
        start = -wall_length * 0.5 + block_width * 0.5
        z = 0.14 + course_height * (course + 0.5)
        for block in range(count):
            cube(
                collection, root, f"mura_segment_block_{course}_{block}",
                (block_width - 0.014, 0.76, course_height - 0.018),
                (start + block * block_width, 0.0, z), "limestone",
            )
    cube(
        collection, root, "mura_segment_blue_band",
        (4.10, 0.82, 0.16), (0.0, 0.0, 0.44), "frieze",
    )
    cube(
        collection, root, "mura_segment_coping",
        (4.14, 0.86, 0.13), (0.0, 0.0, 1.61), "limestone",
    )
    for index, x in enumerate((-1.78, -1.18, -0.59, 0.0, 0.59, 1.18, 1.78)):
        cube(
            collection, root, f"mura_segment_merlon_{index}",
            (0.34, 0.48, 0.39), (x, 0.0, 1.84), "limestone",
        )


def mine_cart(collection, root, prefix, location) -> None:
    x, y, z = location
    cube(collection, root, f"{prefix}_box", (0.68, 0.56, 0.36), (x, y, z + 0.42), "crate_wood", rotation=(0.06, 0.0, 0.0))
    cube(collection, root, f"{prefix}_ore", (0.56, 0.44, 0.12), (x, y, z + 0.64), "mine_rock")
    for index, (dx, dy) in enumerate(((-0.30, -0.23), (0.30, -0.23), (-0.30, 0.23), (0.30, 0.23))):
        cylinder(collection, root, f"{prefix}_wheel_{index}", 0.13, 0.07, (x + dx, y + dy, z + 0.18), "dark_wood", 10, rotation=(pi * 0.5, 0.0, 0.0))
    for ore_index, (dx, dy, dz) in enumerate(((-0.16, -0.05, 0.69), (0.10, 0.08, 0.70), (0.19, -0.12, 0.68))):
        sphere(collection, root, f"{prefix}_ore_chunk_{ore_index}", (0.12, 0.10, 0.09), (x + dx, y + dy, z + dz), "mine_rock", 7, 4, jitter=0.12, seed=150 + ore_index)


def build_miniera() -> None:
    collection, root = make_asset_collection("miniera")
    cube(collection, root, "miniera_ground", (4.25, 3.92, 0.14), (0.0, 0.0, 0.07), "dirt")
    rng = random.Random(90210)
    # Rock clusters form a horseshoe so the timbered black entrance remains readable.
    rock_index = 0
    for row, y in enumerate((-0.25, 0.32, 0.88, 1.34)):
        width = 1.78 - row * 0.15
        for column in range(7 - row):
            x = -width + column * (width * 2.0 / max(1, 6 - row))
            if y < 0.42 and abs(x) < 0.58:
                continue
            radius = rng.uniform(0.34, 0.52)
            z = 0.18 + row * 0.30 + rng.uniform(-0.06, 0.10)
            sphere(
                collection, root, f"miniera_rock_{rock_index}",
                (radius, radius * rng.uniform(0.78, 1.06), radius * rng.uniform(0.78, 1.18)),
                (x + rng.uniform(-0.12, 0.12), y, z + radius * 0.7),
                "mine_rock", 8, 5, jitter=0.18, seed=1000 + rock_index,
            )
            rock_index += 1
    for side in (-1, 1):
        for row in range(3):
            x = side * (0.72 + row * 0.32)
            y = -0.52 + row * 0.30
            sphere(
                collection, root, f"miniera_entrance_rock_{side}_{row}",
                (0.44, 0.40, 0.48), (x, y, 0.54 + row * 0.18),
                "mine_rock", 8, 5, jitter=0.16, seed=1200 + row + (10 if side > 0 else 0),
            )
    cube(collection, root, "miniera_dark_tunnel", (1.15, 0.09, 1.18), (0.0, -0.66, 0.78), "dark_wood")
    for side in (-1, 1):
        beam_between(collection, root, f"miniera_upright_{side}", (side * 0.60, -0.76, 0.14), (side * 0.53, -0.76, 1.47), 0.16, "crate_wood")
    beam_between(collection, root, "miniera_lintel", (-0.61, -0.76, 1.43), (0.61, -0.76, 1.43), 0.18, "crate_wood")
    for side in (-1, 1):
        beam_between(collection, root, f"miniera_brace_{side}", (side * 0.56, -0.77, 1.30), (side * 0.88, -0.45, 0.82), 0.12, "crate_wood")
    for rail_side in (-1, 1):
        beam_between(collection, root, f"miniera_rail_{rail_side}", (rail_side * 0.31, -1.85, 0.18), (rail_side * 0.31, -0.28, 0.22), 0.07, "dark_wood")
    for sleeper in range(7):
        y = -1.78 + sleeper * 0.24
        cube(collection, root, f"miniera_sleeper_{sleeper}", (0.92, 0.10, 0.07), (0.0, y, 0.17), "crate_wood")
    mine_cart(collection, root, "miniera_cart", (0.0, -1.26, 0.13))
    for ore_index in range(7):
        sphere(
            collection, root, f"miniera_loose_ore_{ore_index}",
            (0.13, 0.12, 0.11),
            (-1.15 + 0.20 * ore_index, -1.25 + 0.08 * (ore_index % 3), 0.22),
            "mine_rock", 7, 4, jitter=0.18, seed=1600 + ore_index,
        )


def sack(collection, root, prefix, location, scale_factor=1.0) -> None:
    x, y, z = location
    sphere(collection, root, f"{prefix}_sack", (0.23 * scale_factor, 0.17 * scale_factor, 0.31 * scale_factor), (x, y, z + 0.30 * scale_factor), "white_wool", 8, 5)
    cylinder(collection, root, f"{prefix}_tie", 0.055 * scale_factor, 0.06 * scale_factor, (x, y, z + 0.61 * scale_factor), "rope", 7)


def build_deposito() -> None:
    collection, root = make_asset_collection("deposito")
    cube(collection, root, "deposito_base", (4.28, 3.48, 0.17), (0.0, 0.0, 0.085), "paving")
    cube(collection, root, "deposito_back_wall", (3.75, 0.23, 1.27), (0.0, 1.20, 0.80), "plaster")
    frieze_band(collection, root, "deposito_back", 3.78, 1.075, 1.40)
    for index, (x, y) in enumerate(((-1.72, -1.20), (1.72, -1.20), (-1.72, 1.13), (1.72, 1.13))):
        cylinder(collection, root, f"deposito_post_{index}", 0.10, 1.62, (x, y, 0.98), "dark_wood", 9)
        cube(collection, root, f"deposito_post_cap_{index}", (0.25, 0.25, 0.12), (x, y, 1.80), "crate_wood")
    tile_roof(collection, root, "deposito", 4.12, 3.02, 1.84, 2.38, ridges=12)
    cube(collection, root, "deposito_front_beam", (3.72, 0.17, 0.18), (0.0, -1.21, 1.77), "dark_wood")
    crate(collection, root, "deposito_crate_a", (1.30, -0.65, 0.17), (0.52, 0.52, 0.52))
    crate(collection, root, "deposito_crate_b", (0.77, -0.78, 0.17), (0.43, 0.43, 0.40))
    crate(collection, root, "deposito_crate_c", (1.26, 0.17, 0.17), (0.58, 0.50, 0.42))
    amphora(collection, root, "deposito_amphora_a", (-1.34, -0.75, 0.17), 1.08)
    amphora(collection, root, "deposito_amphora_b", (-0.91, -0.84, 0.17), 0.87)
    amphora(collection, root, "deposito_amphora_c", (-1.43, 0.03, 0.17), 0.78)
    barrel(collection, root, "deposito_barrel_a", (0.20, -0.82, 0.17), 0.20, 0.48)
    barrel(collection, root, "deposito_barrel_b", (0.35, 0.13, 0.17), 0.22, 0.52)
    sack(collection, root, "deposito_sack_a", (-0.38, 0.24, 0.17), 1.05)
    sack(collection, root, "deposito_sack_b", (-0.72, 0.14, 0.17), 0.88)
    cube(collection, root, "deposito_banner", (0.36, 0.035, 0.70), (1.57, -1.29, 1.15), "blue_cloth")
    cylinder(collection, root, "deposito_banner_rod", 0.025, 0.60, (1.57, -1.32, 1.54), "bronze", 8, rotation=(0.0, pi * 0.5, 0.0))


def boat_hull(collection, root, prefix, location) -> None:
    x, y, z = location
    vertices = [
        (-0.92, 0.0, 0.28), (-0.46, -0.34, 0.28), (0.46, -0.34, 0.28), (0.92, 0.0, 0.28),
        (0.46, 0.34, 0.28), (-0.46, 0.34, 0.28),
        (-0.56, 0.0, -0.05), (0.0, -0.13, -0.15), (0.56, 0.0, -0.05), (0.0, 0.13, -0.15),
    ]
    faces = [
        (0, 1, 7, 6), (1, 2, 8, 7), (2, 3, 8),
        (3, 4, 9, 8), (4, 5, 6, 9), (5, 0, 6),
        (6, 7, 8, 9),
    ]
    mesh_object(collection, root, f"{prefix}_hull", vertices, faces, "dark_wood", (x, y, z))
    for bench_index, bx in enumerate((-0.33, 0.0, 0.33)):
        cube(collection, root, f"{prefix}_bench_{bench_index}", (0.10, 0.58, 0.055), (x + bx, y, z + 0.30), "crate_wood")
    beam_between(collection, root, f"{prefix}_oar_a", (x - 0.24, y - 0.08, z + 0.34), (x - 0.68, y - 0.72, z + 0.14), 0.045, "crate_wood", round_beam=True)
    beam_between(collection, root, f"{prefix}_oar_b", (x + 0.20, y + 0.08, z + 0.34), (x + 0.60, y + 0.70, z + 0.14), 0.045, "crate_wood", round_beam=True)


def build_porto() -> None:
    collection, root = make_asset_collection("porto")
    # T-shaped timber pier: broad working deck at the house, narrow approach at front.
    cube(collection, root, "porto_back_deck", (4.25, 1.58, 0.18), (0.0, 0.82, 0.30), "dock_wood")
    for side in (-1, 1):
        cube(collection, root, f"porto_front_arm_{side}", (0.75, 2.36, 0.18), (side * 1.55, -0.75, 0.30), "dock_wood")
    for plank_index, x in enumerate((-1.84, -1.23, -0.62, 0.0, 0.62, 1.23, 1.84)):
        cube(collection, root, f"porto_back_plank_gap_{plank_index}", (0.035, 1.52, 0.20), (x, 0.82, 0.31), "dark_wood")
    for plank_index, y in enumerate((-1.75, -1.30, -0.85, -0.40, 0.05)):
        for side in (-1, 1):
            cube(collection, root, f"porto_front_plank_gap_{plank_index}_{side}", (0.70, 0.035, 0.20), (side * 1.55, y, 0.31), "dark_wood")
    # Small plastered harbour office at the back of the dock.
    cube(collection, root, "porto_house", (2.90, 1.20, 1.25), (0.54, 1.02, 1.01), "plaster")
    cube(collection, root, "porto_house_foot", (3.02, 1.28, 0.18), (0.54, 1.02, 0.48), "limestone")
    frieze_band(collection, root, "porto_house", 2.96, 0.40, 1.55)
    door(collection, root, "porto_door", 1.12, 0.40, 0.40, 0.54, 0.86)
    window(collection, root, "porto_window", -0.36, 0.40, 1.08, 0.36, 0.40)
    tile_roof(collection, root, "porto_house", 3.18, 1.58, 1.62, 1.96, x_offset=0.54, y_offset=1.02, ridges=10)
    piling_positions = [
        (-1.93, 0.12), (1.93, 0.12), (-1.93, 1.52), (1.93, 1.52),
        (-1.92, -1.80), (1.92, -1.80), (-1.18, -1.80), (1.18, -1.80),
    ]
    for index, (x, y) in enumerate(piling_positions):
        cylinder(collection, root, f"porto_piling_{index}", 0.11, 1.10, (x, y, 0.28), "dock_wood", 9)
        cylinder(collection, root, f"porto_piling_rope_{index}", 0.13, 0.10, (x, y, 0.55), "rope", 9)
    rope_segments = [
        ((-1.93, 0.12, 0.65), (-1.93, 1.52, 0.68)),
        ((1.93, 0.12, 0.65), (1.93, 1.52, 0.68)),
        ((-1.92, -1.80, 0.62), (-1.92, 0.12, 0.65)),
        ((1.92, -1.80, 0.62), (1.92, 0.12, 0.65)),
    ]
    for index, (start, end) in enumerate(rope_segments):
        beam_between(collection, root, f"porto_rope_{index}", start, end, 0.055, "rope", round_beam=True)
    boat_hull(collection, root, "porto_boat", (-0.02, -1.15, 0.40))
    crate(collection, root, "porto_crate_a", (-1.52, 0.53, 0.40), (0.42, 0.42, 0.42))
    crate(collection, root, "porto_crate_b", (-1.52, 1.03, 0.40), (0.36, 0.36, 0.34))


def build_scuola() -> None:
    collection, root = make_asset_collection("scuola")
    cube(collection, root, "scuola_paved_base", (4.28, 3.62, 0.18), (0.0, 0.0, 0.09), "paving")
    cube(collection, root, "scuola_body", (3.86, 2.20, 1.42), (0.0, 0.48, 0.88), "plaster")
    cube(collection, root, "scuola_stone_foot", (3.98, 2.30, 0.24), (0.0, 0.48, 0.29), "limestone")
    frieze_band(collection, root, "scuola_front", 3.90, -0.635, 1.49)
    cube(collection, root, "scuola_side_frieze", (0.12, 2.16, 0.17), (1.94, 0.48, 1.49), "frieze")
    for index, x in enumerate((-1.55, -0.52, 0.52, 1.55)):
        column(collection, root, f"scuola_column_{index}", (x, -1.38, 0.18), 1.42, 0.105)
    cube(collection, root, "scuola_porch_beam", (3.58, 0.20, 0.18), (0.0, -1.38, 1.58), "limestone")
    cube(collection, root, "scuola_porch_frieze", (3.52, 0.12, 0.16), (0.0, -1.49, 1.43), "frieze")
    tile_roof(collection, root, "scuola", 4.18, 3.38, 1.67, 2.31, y_offset=0.10, ridges=13)
    door(collection, root, "scuola_door", 1.25, -0.635, 0.18, 0.58, 0.98)
    window(collection, root, "scuola_window", 1.945, 0.72, 1.00, 0.40, 0.44, side=True)
    for step, (width, y, height) in enumerate(((2.55, -1.67, 0.15), (2.08, -1.84, 0.10), (1.62, -1.97, 0.06))):
        cube(collection, root, f"scuola_step_{step}", (width, 0.34, height), (0.0, y, height * 0.5), "limestone")

    cube(collection, root, "scuola_teaching_table", (1.72, 0.52, 0.10), (-0.25, -1.02, 0.64), "dark_wood")
    for index, x in enumerate((-0.90, 0.40)):
        cube(collection, root, f"scuola_table_leg_{index}_a", (0.10, 0.10, 0.48), (x, -1.20, 0.40), "dark_wood")
        cube(collection, root, f"scuola_table_leg_{index}_b", (0.10, 0.10, 0.48), (x, -0.84, 0.40), "dark_wood")
    for index, x in enumerate((-0.72, -0.22, 0.28)):
        cube(collection, root, f"scuola_tablet_{index}", (0.37, 0.25, 0.035), (x, -1.02, 0.71), "bronze")
    for index, z in enumerate((0.69, 0.83, 0.97)):
        cylinder(
            collection, root, f"scuola_scroll_{index}", 0.075, 0.58,
            (-1.28, -0.68, z), "white_wool", 10, rotation=(0.0, pi * 0.5, 0.0),
        )
    cube(collection, root, "scuola_scroll_shelf", (1.05, 0.24, 0.09), (-1.28, -0.59, 0.61), "dark_wood")

    cube(collection, root, "scuola_sundial_pedestal", (0.58, 0.58, 0.58), (1.62, -1.14, 0.47), "limestone")
    cube(collection, root, "scuola_sundial_cap", (0.70, 0.70, 0.11), (1.62, -1.14, 0.815), "limestone")
    cylinder(collection, root, "scuola_sundial_face", 0.26, 0.045, (1.62, -1.14, 0.89), "bronze", 16)
    beam_between(
        collection, root, "scuola_sundial_gnomon",
        (1.62, -1.14, 0.90), (1.62, -1.02, 1.18), 0.025, "bronze", round_beam=True,
    )


def build_mercato() -> None:
    collection, root = make_asset_collection("mercato")
    cube(collection, root, "mercato_paved_base", (4.30, 3.82, 0.18), (0.0, 0.0, 0.09), "paving")
    cube(collection, root, "mercato_back_shop", (3.82, 1.12, 1.20), (0.0, 1.05, 0.78), "plaster")
    cube(collection, root, "mercato_back_foot", (3.94, 1.22, 0.22), (0.0, 1.05, 0.28), "limestone")
    frieze_band(collection, root, "mercato_back", 3.86, 0.47, 1.34)
    tile_roof(collection, root, "mercato_back", 4.08, 1.52, 1.43, 1.82, y_offset=1.03, ridges=12)

    for index, x in enumerate((-1.65, -0.55, 0.55, 1.65)):
        column(collection, root, f"mercato_column_{index}", (x, -1.18, 0.18), 1.40, 0.105)
    cube(collection, root, "mercato_portico_beam", (3.72, 0.18, 0.17), (0.0, -1.18, 1.61), "limestone")
    cube(collection, root, "mercato_portico_frieze", (3.66, 0.12, 0.15), (0.0, -1.29, 1.45), "frieze")

    for index, x in enumerate((-1.10, 0.0, 1.10)):
        cube(collection, root, f"mercato_counter_{index}", (0.88, 0.48, 0.68), (x, -0.36, 0.52), "crate_wood")
        cube(collection, root, f"mercato_counter_top_{index}", (0.98, 0.58, 0.10), (x, -0.36, 0.91), "dark_wood")
        for side in (-1, 1):
            post_with_point(
                collection, root, f"mercato_awning_post_{index}_{side}",
                x + side * 0.43, -0.36, 0.90, 1.00, 0.045, "dark_wood",
            )
        cube(
            collection, root, f"mercato_awning_{index}", (0.98, 0.78, 0.075),
            (x, -0.31, 1.76), "blue_cloth", rotation=(0.10, 0.0, 0.0),
        )

    amphora(collection, root, "mercato_amphora_a", (-1.72, 0.30, 0.18), 0.92)
    amphora(collection, root, "mercato_amphora_b", (-1.38, 0.34, 0.18), 0.72)
    crate(collection, root, "mercato_crate", (1.56, 0.28, 0.18), (0.52, 0.46, 0.42))
    sack(collection, root, "mercato_sack_a", (1.22, 0.31, 0.18), 0.78)
    sack(collection, root, "mercato_sack_b", (0.82, 0.34, 0.18), 0.66)

    # A bronze balance makes the market silhouette readable from the game camera.
    cylinder(collection, root, "mercato_scale_post", 0.035, 0.72, (0.0, -0.34, 1.31), "bronze", 8)
    beam_between(
        collection, root, "mercato_scale_beam",
        (-0.34, -0.34, 1.62), (0.34, -0.34, 1.62), 0.045, "bronze", round_beam=True,
    )
    for side in (-1, 1):
        beam_between(
            collection, root, f"mercato_scale_chain_{side}",
            (side * 0.28, -0.34, 1.62), (side * 0.28, -0.34, 1.35), 0.018, "bronze", round_beam=True,
        )
        cylinder(
            collection, root, f"mercato_scale_pan_{side}", 0.16, 0.025,
            (side * 0.28, -0.34, 1.33), "bronze", 12,
        )


BUILDERS = (
    build_oikos,
    build_stratopedon,
    build_pyrgos,
    build_campo,
    build_allevamento,
    build_palizzata,
    build_mura,
    build_miniera,
    build_deposito,
    build_porto,
    build_scuola,
    build_mercato,
)

EXTRA_BUILDERS = (
    build_palizzata_segment,
    build_mura_segment,
)

PRIMARY_NAMES = (
    "oikos", "stratopedon", "pyrgos", "campo", "allevamento",
    "palizzata", "mura", "miniera", "deposito", "porto", "scuola", "mercato",
)


def collection_meshes(collection: bpy.types.Collection) -> list[bpy.types.Object]:
    return [obj for obj in collection.all_objects if obj.type == "MESH"]


def collection_bounds(collection: bpy.types.Collection) -> tuple[Vector, Vector]:
    bpy.context.view_layer.update()
    points = []
    for obj in collection_meshes(collection):
        points.extend(obj.matrix_world @ Vector(corner) for corner in obj.bound_box)
    if not points:
        return Vector((0.0, 0.0, 0.0)), Vector((0.0, 0.0, 0.0))
    return (
        Vector((min(p.x for p in points), min(p.y for p in points), min(p.z for p in points))),
        Vector((max(p.x for p in points), max(p.y for p in points), max(p.z for p in points))),
    )


def normalize_asset(name: str) -> None:
    collection = ASSET_COLLECTIONS[name]
    root = ASSET_ROOTS[name]
    minimum, maximum = collection_bounds(collection)
    shift = Vector((-(minimum.x + maximum.x) * 0.5, -(minimum.y + maximum.y) * 0.5, -minimum.z))
    meshes = collection_meshes(collection)
    for obj in meshes:
        obj.location += shift
    bpy.context.view_layer.update()
    minimum, maximum = collection_bounds(collection)
    size = maximum - minimum
    factor = min(1.0, 4.35 / max(size.x, 1e-5), 4.35 / max(size.y, 1e-5), 3.15 / max(size.z, 1e-5))
    if factor < 0.9999:
        for obj in meshes:
            obj.location *= factor
            obj.scale *= factor
    root.location = (0.0, 0.0, 0.0)
    root.scale = (1.0, 1.0, 1.0)
    bpy.context.view_layer.update()
    minimum, maximum = collection_bounds(collection)
    triangle_count = sum(max(1, len(poly.vertices) - 2) for obj in meshes for poly in obj.data.polygons)
    ASSET_REPORT[name] = {
        "objects": len(meshes),
        "triangles": triangle_count,
        "minimum": tuple(round(value, 4) for value in minimum),
        "maximum": tuple(round(value, 4) for value in maximum),
        "size": tuple(round(value, 4) for value in (maximum - minimum)),
    }


def export_assets() -> None:
    MODEL_DIR.mkdir(parents=True, exist_ok=True)
    for name, collection in ASSET_COLLECTIONS.items():
        filepath = MODEL_DIR / f"{name}.obj"
        bpy.ops.wm.obj_export(
            filepath=str(filepath),
            collection=collection.name,
            forward_axis="NEGATIVE_Z",
            up_axis="Y",
            global_scale=1.0,
            apply_modifiers=True,
            apply_transform=True,
            export_selected_objects=False,
            export_uv=True,
            export_normals=True,
            export_materials=True,
            export_pbr_extensions=True,
            path_mode="RELATIVE",
            export_triangulated_mesh=True,
            export_object_groups=False,
            export_material_groups=False,
            export_vertex_groups=False,
            export_smooth_groups=True,
        )
        ASSET_REPORT[name]["obj_bytes"] = filepath.stat().st_size
        with filepath.open("r", encoding="utf-8", errors="ignore") as handle:
            ASSET_REPORT[name]["exported_triangles"] = sum(1 for line in handle if line.startswith("f "))


def look_at(obj: bpy.types.Object, target: tuple[float, float, float]) -> None:
    direction = Vector(target) - obj.location
    obj.rotation_euler = direction.to_track_quat("-Z", "Y").to_euler()


def preview_material(name: str, color: tuple[float, float, float, float], emission=False) -> bpy.types.Material:
    material = bpy.data.materials.new(name)
    material.use_nodes = True
    shader = material.node_tree.nodes.get("Principled BSDF")
    shader.inputs["Base Color"].default_value = color
    shader.inputs["Roughness"].default_value = 0.82
    if emission:
        shader.inputs["Emission Color"].default_value = color
        shader.inputs["Emission Strength"].default_value = 1.8
    return material


def render_preview() -> None:
    preview = bpy.data.scenes.new("Diadochi Buildings Preview")
    bpy.context.window.scene = preview
    preview.render.engine = "BLENDER_EEVEE"
    preview.render.resolution_x = 1600
    preview.render.resolution_y = 1200
    preview.render.resolution_percentage = 100
    preview.render.image_settings.file_format = "PNG"
    preview.render.filepath = str(PREVIEW_PATH)
    preview.render.film_transparent = False
    preview.world = bpy.data.worlds.new("preview_world")
    preview.world.color = (0.008, 0.012, 0.020)
    preview.view_settings.look = "AgX - Medium High Contrast"

    positions: list[tuple[float, float, float]] = []
    # Supplementary repeatable pieces remain in the master file but do not alter
    # the primary-model comparison sheet used for visual regression checks.
    names = list(PRIMARY_NAMES)
    columns = 4
    rows = (len(names) + columns - 1) // columns
    for index, name in enumerate(names):
        col = index % columns
        row = index // columns
        position = ((col - (columns - 1) * 0.5) * 5.15, ((rows - 1) * 0.5 - row) * 7.35, 0.0)
        positions.append(position)
        instance = bpy.data.objects.new(f"preview_{name}", None)
        instance.instance_type = "COLLECTION"
        instance.instance_collection = ASSET_COLLECTIONS[name]
        instance.location = position
        preview.collection.objects.link(instance)

    ground_material = preview_material("preview_ground", (0.025, 0.034, 0.047, 1.0))
    bpy.context.view_layer.objects.active = None
    ground_mesh = bpy.data.meshes.new("preview_ground_mesh")
    ground_mesh.from_pydata([(-11.5, -10.8, -0.05), (11.5, -10.8, -0.05), (11.5, 10.8, -0.05), (-11.5, 10.8, -0.05)], [], [(0, 1, 2, 3)])
    ground_mesh.materials.append(ground_material)
    ground = bpy.data.objects.new("preview_ground", ground_mesh)
    preview.collection.objects.link(ground)

    camera_data = bpy.data.cameras.new("preview_camera")
    camera = bpy.data.objects.new("preview_camera", camera_data)
    preview.collection.objects.link(camera)
    camera.location = (0.0, -30.0, 21.0)
    camera_data.type = "ORTHO"
    camera_data.ortho_scale = 34.0
    look_at(camera, (0.0, 0.0, 0.9))
    preview.camera = camera

    sun_data = bpy.data.lights.new("preview_sun", "SUN")
    sun_data.energy = 2.2
    sun_data.angle = 0.32
    sun = bpy.data.objects.new("preview_sun", sun_data)
    sun.rotation_euler = (0.55, -0.48, -0.48)
    preview.collection.objects.link(sun)
    fill_data = bpy.data.lights.new("preview_fill", "AREA")
    fill_data.energy = 1500.0
    fill_data.shape = "DISK"
    fill_data.size = 8.0
    fill = bpy.data.objects.new("preview_fill", fill_data)
    fill.location = (-8.0, -7.0, 11.0)
    look_at(fill, (0.0, 0.0, 0.8))
    preview.collection.objects.link(fill)

    label_material = preview_material("preview_label", (0.78, 0.66, 0.34, 1.0), emission=True)
    for name, position in zip(names, positions):
        curve = bpy.data.curves.new(f"preview_label_{name}", "FONT")
        curve.body = name.upper()
        curve.align_x = "CENTER"
        curve.align_y = "CENTER"
        curve.size = 0.34
        curve.extrude = 0.006
        curve.materials.append(label_material)
        label = bpy.data.objects.new(f"preview_label_{name}", curve)
        label.location = (position[0], position[1] - 1.98, 0.22)
        label.rotation_mode = "QUATERNION"
        label.rotation_quaternion = (camera.location - label.location).to_track_quat("Z", "Y")
        preview.collection.objects.link(label)

    bpy.ops.render.render(write_still=True)


def print_report() -> None:
    print("ASSET_REPORT_BEGIN")
    for name, report in ASSET_REPORT.items():
        size = report["size"]
        print(
            f"ASSET {name:12s} objects={report['objects']:3d} "
            f"triangles={report['exported_triangles']:6d} "
            f"bounds={size[0]:.3f}x{size[1]:.3f}x{size[2]:.3f} "
            f"obj_bytes={report['obj_bytes']}"
        )
    print("ASSET_REPORT_END")


def main() -> None:
    global ASSET_SCENE
    MODEL_DIR.mkdir(parents=True, exist_ok=True)
    TEXTURE_DIR.mkdir(parents=True, exist_ok=True)
    reset_blender()
    bpy.context.preferences.filepaths.save_version = 0
    ASSET_SCENE = bpy.context.scene
    ASSET_SCENE.name = "Diadochi Building Assets"
    derive_surface_maps(ATLAS_PATH)
    make_materials()
    for builder in (*BUILDERS, *EXTRA_BUILDERS):
        builder()
    for name in ASSET_COLLECTIONS:
        normalize_asset(name)
    export_assets()
    render_preview()
    bpy.ops.wm.save_as_mainfile(filepath=str(BLEND_PATH), compress=True)
    print_report()
    print(f"MASTER_BLEND {BLEND_PATH}")
    print(f"PREVIEW {PREVIEW_PATH}")


if __name__ == "__main__":
    main()
