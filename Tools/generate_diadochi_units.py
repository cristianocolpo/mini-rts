#!/usr/bin/env python3
"""Generate the four animated Diadochi unit assets in Blender 5.1.

Run from the repository root with:
    blender --background --python Tools/generate_diadochi_units.py

All geometry and animation is procedural and project-owned.  Each unit is a
single skinned mesh driven by a small armature.  The same evaluated mesh is used
for the static OBJ and the frame-baked MRTSUNT1 runtime file, so the authoring
and game assets cannot silently drift apart. Two deterministic, topology-stable
LOD meshes are decimated in rest pose and then baked through the same clips.
"""

from __future__ import annotations

from array import array
from dataclasses import dataclass, field
import json
from math import cos, floor, pi, sin, sqrt
from pathlib import Path
import struct
import sys

import bpy
from mathutils import Euler, Matrix, Vector


ROOT = Path(__file__).resolve().parents[1]
TEXTURE_DIR = ROOT / "Sources/MiniRTS/Assets/Generated/Textures"
MODEL_DIR = ROOT / "Sources/MiniRTS/Assets/Generated/Models/Units"
ATLAS_PATH = TEXTURE_DIR / "diadochi-unit-material-atlas-v2.png"
NORMAL_PATH = TEXTURE_DIR / "diadochi-unit-normal-atlas-v2.png"
ORM_PATH = TEXTURE_DIR / "diadochi-unit-orm-atlas-v2.png"
BLEND_PATH = MODEL_DIR / "diadochi-units-v2.blend"
PREVIEW_PATH = MODEL_DIR / "diadochi-units-contact-sheet.png"
WORKER_PREVIEW_PATH = MODEL_DIR / "diadochi-worker-actions-contact-sheet.png"
MANIFEST_PATH = MODEL_DIR / "unit-animation-manifest.json"

FRAMES_PER_CLIP = 6
FORMAT_MAGIC = b"MRTSUNT1"
FORMAT_VERSION = 1
LOD_LEVELS = (
    ("lod1", 0.55, "medium-distance animated mesh"),
    ("lod2", 0.28, "far-distance animated mesh"),
)

ATLAS_CELLS = {
    "linen": 0,
    "red_cloth": 1,
    "blue_team_cloth": 2,
    "skin": 3,
    "bronze": 4,
    "leather": 5,
    "dark_leather": 6,
    "wood": 7,
    "iron": 8,
    "rope": 9,
    "horse_black": 10,
    "horse_white": 11,
    "hair": 12,
    "gold_trim": 13,
    "dirt": 14,
    "greenery": 15,
}

TEAM_MASK_MATERIALS = {"blue_team_cloth"}
MATERIALS: dict[str, bpy.types.Material] = {}


@dataclass(frozen=True)
class BoneDef:
    name: str
    head: tuple[float, float, float]
    tail: tuple[float, float, float]
    parent: str | None = None


@dataclass(frozen=True)
class ClipDef:
    name: str
    fps: float
    loop: bool
    description: str


@dataclass
class UnitAsset:
    name: str
    collection: bpy.types.Collection
    armature: bpy.types.Object
    mesh: bpy.types.Object
    clips: list[ClipDef]
    pose_function: object
    actions: dict[str, bpy.types.Action] = field(default_factory=dict)
    report: dict[str, object] = field(default_factory=dict)


UNIT_ASSETS: dict[str, UnitAsset] = {}


def reset_blender() -> None:
    bpy.ops.wm.read_factory_settings(use_empty=True)
    for datablocks in (
        bpy.data.meshes,
        bpy.data.armatures,
        bpy.data.curves,
        bpy.data.materials,
        bpy.data.cameras,
        bpy.data.lights,
        bpy.data.actions,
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


def tile_range(index: int, extent: int) -> tuple[int, int]:
    """Return inclusive pixel bounds, also for atlases not divisible by four."""
    start = floor(index * extent / 4)
    end = max(start, floor((index + 1) * extent / 4) - 1)
    return start, min(extent - 1, end)


def derive_surface_maps(atlas_path: Path) -> None:
    if not atlas_path.exists():
        raise FileNotFoundError(f"Missing unit material atlas: {atlas_path}")

    source = bpy.data.images.load(str(atlas_path), check_existing=False)
    source.colorspace_settings.name = "Non-Color"
    width, height = source.size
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
    strengths = (4.5, 3.5, 3.5, 2.0, 3.0, 4.0, 4.2, 4.0,
                 3.0, 5.2, 3.2, 3.0, 5.0, 2.8, 4.6, 5.0)
    roughness = (0.86, 0.78, 0.76, 0.68, 0.34, 0.72, 0.80, 0.76,
                 0.31, 0.91, 0.72, 0.79, 0.88, 0.27, 0.94, 0.90)

    for y in range(height):
        tile_y = min(3, int(y * 4 / height))
        y0, y1 = tile_range(tile_y, height)
        ym, yp = max(y0, y - 1), min(y1, y + 1)
        for x in range(width):
            tile_x = min(3, int(x * 4 / width))
            x0, x1 = tile_range(tile_x, width)
            xm, xp = max(x0, x - 1), min(x1, x + 1)
            # Blender image rows run bottom-up; atlas names are top-down.
            cell = (3 - tile_y) * 4 + tile_x
            center = y * width + x
            dx = (luminance[y * width + xp] - luminance[y * width + xm]) * strengths[cell]
            dy = (luminance[yp * width + x] - luminance[ym * width + x]) * strengths[cell]
            inv_len = 1.0 / sqrt(dx * dx + dy * dy + 1.0)
            offset = center * 4
            normal[offset] = 0.5 - 0.5 * dx * inv_len
            normal[offset + 1] = 0.5 - 0.5 * dy * inv_len
            normal[offset + 2] = 0.5 + 0.5 * inv_len
            normal[offset + 3] = 1.0

            local_average = (
                luminance[y * width + xm] + luminance[y * width + xp]
                + luminance[ym * width + x] + luminance[yp * width + x]
            ) * 0.25
            crevice = max(0.0, local_average - luminance[center])
            orm[offset] = max(0.55, min(1.0, 0.97 - crevice * 1.9))
            orm[offset + 1] = roughness[cell]
            orm[offset + 2] = 0.90 if cell in (4, 8, 13) else 0.0
            orm[offset + 3] = 1.0

    save_float_image(NORMAL_PATH, width, height, normal)
    save_float_image(ORM_PATH, width, height, orm)
    bpy.data.images.remove(source)
    print(f"SURFACE_MAPS {width}x{height} normal={NORMAL_PATH.name} orm={ORM_PATH.name}")


def make_materials() -> None:
    color_image = bpy.data.images.load(str(ATLAS_PATH), check_existing=True)
    color_image.colorspace_settings.name = "sRGB"
    normal_image = bpy.data.images.load(str(NORMAL_PATH), check_existing=True)
    normal_image.colorspace_settings.name = "Non-Color"
    orm_image = bpy.data.images.load(str(ORM_PATH), check_existing=True)
    orm_image.colorspace_settings.name = "Non-Color"

    for name, cell in ATLAS_CELLS.items():
        material = bpy.data.materials.new(f"diadochi_unit_{name}")
        material.use_nodes = True
        material["atlas_cell"] = cell
        material["team_mask"] = 1.0 if name in TEAM_MASK_MATERIALS else 0.0
        nodes = material.node_tree.nodes
        links = material.node_tree.links
        nodes.clear()
        output = nodes.new("ShaderNodeOutputMaterial")
        shader = nodes.new("ShaderNodeBsdfPrincipled")
        color = nodes.new("ShaderNodeTexImage")
        color.image = color_image
        normal_tex = nodes.new("ShaderNodeTexImage")
        normal_tex.image = normal_image
        normal_map = nodes.new("ShaderNodeNormalMap")
        normal_map.inputs["Strength"].default_value = 0.52
        orm_tex = nodes.new("ShaderNodeTexImage")
        orm_tex.image = orm_image
        separate = nodes.new("ShaderNodeSeparateColor")
        links.new(color.outputs["Color"], shader.inputs["Base Color"])
        links.new(normal_tex.outputs["Color"], normal_map.inputs["Color"])
        links.new(normal_map.outputs["Normal"], shader.inputs["Normal"])
        links.new(orm_tex.outputs["Color"], separate.inputs["Color"])
        links.new(separate.outputs["Green"], shader.inputs["Roughness"])
        links.new(separate.outputs["Blue"], shader.inputs["Metallic"])
        links.new(shader.outputs["BSDF"], output.inputs["Surface"])
        MATERIALS[name] = material


def atlas_uv(cell: int, u: float, v: float) -> tuple[float, float]:
    col = cell % 4
    row_from_top = cell // 4
    inset = 0.025
    local_u = inset + max(0.0, min(1.0, u)) * (1.0 - inset * 2.0)
    local_v = inset + max(0.0, min(1.0, v)) * (1.0 - inset * 2.0)
    return ((col + local_u) * 0.25, (3 - row_from_top + local_v) * 0.25)


class MeshBuilder:
    def __init__(self) -> None:
        self.vertices: list[tuple[float, float, float]] = []
        self.faces: list[tuple[int, ...]] = []
        self.face_materials: list[str] = []
        self.face_smooth: list[bool] = []
        self.vertex_bones: list[str] = []

    @staticmethod
    def transform_matrix(
        location: tuple[float, float, float],
        scale: tuple[float, float, float],
        rotation: tuple[float, float, float],
    ) -> Matrix:
        return (
            Matrix.Translation(Vector(location))
            @ Euler(rotation, "XYZ").to_matrix().to_4x4()
            @ Matrix.Diagonal((*scale, 1.0))
        )

    def add_shape(
        self,
        vertices: list[tuple[float, float, float]],
        faces: list[tuple[int, ...]],
        material: str,
        bone: str,
        location: tuple[float, float, float] = (0.0, 0.0, 0.0),
        scale: tuple[float, float, float] = (1.0, 1.0, 1.0),
        rotation: tuple[float, float, float] = (0.0, 0.0, 0.0),
        smooth_sides: bool = False,
        cap_count: int = 0,
    ) -> None:
        transform = self.transform_matrix(location, scale, rotation)
        offset = len(self.vertices)
        self.vertices.extend(tuple(transform @ Vector(vertex)) for vertex in vertices)
        self.vertex_bones.extend([bone] * len(vertices))
        self.faces.extend(tuple(offset + index for index in face) for face in faces)
        self.face_materials.extend([material] * len(faces))
        smooth_count = max(0, len(faces) - cap_count)
        self.face_smooth.extend(
            [smooth_sides] * smooth_count + [False] * (len(faces) - smooth_count)
        )

    def box(self, name: str, size, location, material, bone, rotation=(0.0, 0.0, 0.0)) -> None:
        del name
        vertices = [
            (-0.5, -0.5, -0.5), (0.5, -0.5, -0.5),
            (0.5, 0.5, -0.5), (-0.5, 0.5, -0.5),
            (-0.5, -0.5, 0.5), (0.5, -0.5, 0.5),
            (0.5, 0.5, 0.5), (-0.5, 0.5, 0.5),
        ]
        faces = [(0, 3, 2, 1), (4, 5, 6, 7), (0, 1, 5, 4),
                 (1, 2, 6, 5), (2, 3, 7, 6), (3, 0, 4, 7)]
        self.add_shape(vertices, faces, material, bone, location, size, rotation)

    def frustum(self, name: str, bottom, top, depth, location, material, bone, rotation=(0.0, 0.0, 0.0)) -> None:
        del name
        bx, by = bottom[0] * 0.5, bottom[1] * 0.5
        tx, ty = top[0] * 0.5, top[1] * 0.5
        vertices = [(-bx, -by, -0.5), (bx, -by, -0.5), (bx, by, -0.5), (-bx, by, -0.5),
                    (-tx, -ty, 0.5), (tx, -ty, 0.5), (tx, ty, 0.5), (-tx, ty, 0.5)]
        faces = [(0, 3, 2, 1), (4, 5, 6, 7), (0, 1, 5, 4),
                 (1, 2, 6, 5), (2, 3, 7, 6), (3, 0, 4, 7)]
        self.add_shape(vertices, faces, material, bone, location, (1.0, 1.0, depth), rotation)

    def cylinder(self, name: str, radius, depth, location, material, bone, segments=8,
                 rotation=(0.0, 0.0, 0.0), smooth=True) -> None:
        del name
        vertices = []
        for z in (-0.5, 0.5):
            for step in range(segments):
                angle = 2.0 * pi * step / segments
                vertices.append((cos(angle), sin(angle), z))
        faces = []
        for step in range(segments):
            nxt = (step + 1) % segments
            faces.append((step, nxt, segments + nxt, segments + step))
        faces.extend((tuple(reversed(range(segments))), tuple(range(segments, segments * 2))))
        self.add_shape(vertices, faces, material, bone, location, (radius, radius, depth),
                       rotation, smooth_sides=smooth, cap_count=2)

    def cone(self, name: str, radius, depth, location, material, bone, segments=8,
             rotation=(0.0, 0.0, 0.0)) -> None:
        del name
        vertices = []
        for step in range(segments):
            angle = 2.0 * pi * step / segments
            vertices.append((cos(angle), sin(angle), -0.5))
        vertices.append((0.0, 0.0, 0.5))
        tip = len(vertices) - 1
        faces = [(step, (step + 1) % segments, tip) for step in range(segments)]
        faces.append(tuple(reversed(range(segments))))
        self.add_shape(vertices, faces, material, bone, location, (radius, radius, depth),
                       rotation, smooth_sides=False, cap_count=1)

    def sphere(self, name: str, scale, location, material, bone, segments=8, rings=5,
               rotation=(0.0, 0.0, 0.0), smooth=True) -> None:
        del name
        vertices = [(0.0, 0.0, 1.0)]
        for ring in range(1, rings):
            phi = pi * ring / rings
            for step in range(segments):
                theta = 2.0 * pi * step / segments
                vertices.append((sin(phi) * cos(theta), sin(phi) * sin(theta), cos(phi)))
        vertices.append((0.0, 0.0, -1.0))
        bottom = len(vertices) - 1
        faces = []
        for step in range(segments):
            faces.append((0, 1 + step, 1 + (step + 1) % segments))
        for ring in range(rings - 2):
            first = 1 + ring * segments
            next_first = first + segments
            for step in range(segments):
                nxt = (step + 1) % segments
                faces.append((first + step, next_first + step, next_first + nxt, first + nxt))
        last_ring = 1 + (rings - 2) * segments
        for step in range(segments):
            faces.append((last_ring + step, bottom, last_ring + (step + 1) % segments))
        self.add_shape(vertices, faces, material, bone, location, scale, rotation,
                       smooth_sides=smooth)

    def torus(self, name: str, major_radius, minor_radius, location, material, bone,
              major_segments=10, minor_segments=4, rotation=(0.0, 0.0, 0.0)) -> None:
        del name
        vertices = []
        for major in range(major_segments):
            a = 2.0 * pi * major / major_segments
            for minor in range(minor_segments):
                b = 2.0 * pi * minor / minor_segments
                radial = major_radius + minor_radius * cos(b)
                vertices.append((radial * cos(a), radial * sin(a), minor_radius * sin(b)))
        faces = []
        for major in range(major_segments):
            nxt_major = (major + 1) % major_segments
            for minor in range(minor_segments):
                nxt_minor = (minor + 1) % minor_segments
                faces.append((major * minor_segments + minor,
                              nxt_major * minor_segments + minor,
                              nxt_major * minor_segments + nxt_minor,
                              major * minor_segments + nxt_minor))
        self.add_shape(vertices, faces, material, bone, location, (1.0, 1.0, 1.0),
                       rotation, smooth_sides=True)

    def beam(self, name: str, start, end, width, material, bone, round_beam=True,
             segments=8) -> None:
        a, b = Vector(start), Vector(end)
        direction = b - a
        midpoint = (a + b) * 0.5
        rotation = direction.to_track_quat("Z", "Y").to_euler("XYZ")
        if round_beam:
            self.cylinder(name, width * 0.5, direction.length, tuple(midpoint), material,
                          bone, segments, tuple(rotation), smooth=True)
        else:
            self.box(name, (width, width, direction.length), tuple(midpoint), material,
                     bone, tuple(rotation))


def project_uvs(mesh: bpy.types.Mesh) -> None:
    uv_layer = mesh.uv_layers.new(name="AtlasUV")
    for polygon in mesh.polygons:
        material_name = list(ATLAS_CELLS)[polygon.material_index]
        cell = ATLAS_CELLS[material_name]
        normal = polygon.normal
        nx, ny, nz = abs(normal.x), abs(normal.y), abs(normal.z)
        for loop_index in polygon.loop_indices:
            co = mesh.vertices[mesh.loops[loop_index].vertex_index].co
            if nz >= nx and nz >= ny:
                raw_u, raw_v = co.x, co.y
            elif ny >= nx:
                raw_u, raw_v = co.x, co.z
            else:
                raw_u, raw_v = co.y, co.z
            u = (raw_u * 1.17 + 0.5) % 1.0
            v = (raw_v * 1.17 + 0.5) % 1.0
            uv_layer.data[loop_index].uv = atlas_uv(cell, u, v)


def create_armature(name: str, collection: bpy.types.Collection,
                    bones: list[BoneDef]) -> bpy.types.Object:
    data = bpy.data.armatures.new(f"{name}_rig_data")
    armature = bpy.data.objects.new(f"{name}_rig", data)
    collection.objects.link(armature)
    bpy.context.view_layer.objects.active = armature
    armature.select_set(True)
    bpy.ops.object.mode_set(mode="EDIT")
    edit_bones: dict[str, bpy.types.EditBone] = {}
    for definition in bones:
        bone = data.edit_bones.new(definition.name)
        bone.head = definition.head
        bone.tail = definition.tail
        edit_bones[definition.name] = bone
    for definition in bones:
        if definition.parent:
            edit_bones[definition.name].parent = edit_bones[definition.parent]
    bpy.ops.object.mode_set(mode="OBJECT")
    armature.select_set(False)
    armature.show_in_front = True
    armature.display_type = "WIRE"
    return armature


def create_skinned_mesh(name: str, collection: bpy.types.Collection,
                        armature: bpy.types.Object, builder: MeshBuilder) -> bpy.types.Object:
    mesh = bpy.data.meshes.new(f"{name}_mesh_data")
    mesh.from_pydata(builder.vertices, [], builder.faces)
    for material_name in ATLAS_CELLS:
        mesh.materials.append(MATERIALS[material_name])
    mesh.update(calc_edges=True)
    for index, polygon in enumerate(mesh.polygons):
        polygon.material_index = ATLAS_CELLS[builder.face_materials[index]]
        polygon.use_smooth = builder.face_smooth[index]
    project_uvs(mesh)

    obj = bpy.data.objects.new(f"{name}_mesh", mesh)
    collection.objects.link(obj)
    obj.parent = armature
    modifier = obj.modifiers.new(name="Unit rig", type="ARMATURE")
    modifier.object = armature
    groups: dict[str, bpy.types.VertexGroup] = {}
    for bone_name in dict.fromkeys(builder.vertex_bones):
        groups[bone_name] = obj.vertex_groups.new(name=bone_name)
    per_bone: dict[str, list[int]] = {bone_name: [] for bone_name in groups}
    for index, bone_name in enumerate(builder.vertex_bones):
        per_bone[bone_name].append(index)
    for bone_name, indices in per_bone.items():
        groups[bone_name].add(indices, 1.0, "REPLACE")
    return obj


def add_bone(bones: list[BoneDef], name: str, head, tail, parent="root") -> None:
    bones.append(BoneDef(name, tuple(head), tuple(tail), parent))


def human_bones(prefix: str, origin=(0.0, 0.0, 0.0), scale=1.0,
                parent="root", rider=False) -> list[BoneDef]:
    x, y, z = origin
    p = f"{prefix}_" if prefix else ""
    if rider:
        pelvis_z, chest_z, shoulder_z, head_z = 1.30, 1.55, 1.72, 1.91
        knee_z, ankle_z = 1.02, 0.76
        hip_x, knee_x = 0.13, 0.31
    else:
        pelvis_z, chest_z, shoulder_z, head_z = 0.54, 0.81, 0.98, 1.16
        knee_z, ankle_z = 0.31, 0.08
        hip_x, knee_x = 0.09, 0.11
    pelvis_z, chest_z, shoulder_z, head_z = [z + value * scale for value in
                                             (pelvis_z, chest_z, shoulder_z, head_z)]
    knee_z, ankle_z = z + knee_z * scale, z + ankle_z * scale
    bones = [
        BoneDef(f"{p}pelvis", (x, y, pelvis_z), (x, y, chest_z), parent),
        BoneDef(f"{p}torso", (x, y, chest_z), (x, y, shoulder_z), f"{p}pelvis"),
        BoneDef(f"{p}head", (x, y, shoulder_z), (x, y, head_z), f"{p}torso"),
    ]
    for side, sign in (("l", -1.0), ("r", 1.0)):
        shoulder = (x + sign * 0.17 * scale, y, shoulder_z - 0.02 * scale)
        elbow = (x + sign * 0.24 * scale, y, shoulder_z - 0.22 * scale)
        wrist = (x + sign * 0.25 * scale, y - 0.015 * scale, shoulder_z - 0.43 * scale)
        hip = (x + sign * hip_x * scale, y, pelvis_z)
        if rider:
            knee = (x + sign * knee_x * scale, y - 0.03 * scale, knee_z)
            ankle = (x + sign * 0.29 * scale, y - 0.23 * scale, ankle_z)
        else:
            knee = (x + sign * knee_x * scale, y, knee_z)
            ankle = (x + sign * 0.11 * scale, y - 0.015 * scale, ankle_z)
        bones.extend([
            BoneDef(f"{p}upper_arm_{side}", shoulder, elbow, f"{p}torso"),
            BoneDef(f"{p}lower_arm_{side}", elbow, wrist, f"{p}upper_arm_{side}"),
            BoneDef(f"{p}upper_leg_{side}", hip, knee, f"{p}pelvis"),
            BoneDef(f"{p}lower_leg_{side}", knee, ankle, f"{p}upper_leg_{side}"),
        ])
    return bones


def add_human_geometry(builder: MeshBuilder, prefix: str, origin=(0.0, 0.0, 0.0),
                       scale=1.0, armor=False, helmet=False, rider=False,
                       cloth="linen") -> None:
    x, y, z = origin
    p = f"{prefix}_" if prefix else ""
    if rider:
        pelvis_z, torso_z, shoulder_z, head_center = 1.34, 1.62, 1.75, 1.96
        knee_z, ankle_z = 1.02, 0.77
    else:
        pelvis_z, torso_z, shoulder_z, head_center = 0.57, 0.83, 0.98, 1.18
        knee_z, ankle_z = 0.31, 0.075
    pelvis_z, torso_z, shoulder_z, head_center = [z + value * scale for value in
                                                  (pelvis_z, torso_z, shoulder_z, head_center)]
    knee_z, ankle_z = z + knee_z * scale, z + ankle_z * scale

    builder.frustum("tunic", (0.32 * scale, 0.22 * scale),
                    (0.25 * scale, 0.18 * scale), 0.43 * scale,
                    (x, y, torso_z - 0.05 * scale), cloth, f"{p}torso")
    builder.frustum("skirt", (0.34 * scale, 0.25 * scale),
                    (0.25 * scale, 0.19 * scale), 0.28 * scale,
                    (x, y, pelvis_z + 0.03 * scale),
                    "red_cloth" if armor else cloth, f"{p}pelvis")
    builder.box("team_belt", (0.30 * scale, 0.235 * scale, 0.045 * scale),
                (x, y, pelvis_z + 0.12 * scale), "blue_team_cloth", f"{p}pelvis")
    if armor:
        builder.frustum("cuirass", (0.31 * scale, 0.23 * scale),
                        (0.27 * scale, 0.20 * scale), 0.34 * scale,
                        (x, y - 0.008, torso_z + 0.02 * scale), "linen", f"{p}torso")
        for strip in (-0.11, -0.035, 0.04, 0.115):
            builder.box("armor_strip", (0.052 * scale, 0.025 * scale, 0.27 * scale),
                        (x + strip * scale, y - 0.122 * scale, pelvis_z + 0.06 * scale),
                        "linen", f"{p}pelvis")
    builder.sphere("head", (0.11 * scale, 0.095 * scale, 0.13 * scale),
                   (x, y - 0.008 * scale, head_center), "skin", f"{p}head")
    builder.sphere("hair", (0.115 * scale, 0.10 * scale, 0.07 * scale),
                   (x, y + 0.015 * scale, head_center + 0.085 * scale), "hair", f"{p}head",
                   segments=8, rings=4)
    if not helmet:
        builder.box("headband", (0.22 * scale, 0.198 * scale, 0.024 * scale),
                    (x, y - 0.004 * scale, head_center + 0.102 * scale),
                    "blue_team_cloth", f"{p}head")

    shoulder_z_world = shoulder_z
    for side, sign in (("l", -1.0), ("r", 1.0)):
        shoulder = (x + sign * 0.17 * scale, y, shoulder_z_world - 0.02 * scale)
        elbow = (x + sign * 0.24 * scale, y, shoulder_z_world - 0.22 * scale)
        wrist = (x + sign * 0.25 * scale, y - 0.015 * scale,
                 shoulder_z_world - 0.43 * scale)
        builder.beam("upper_arm", shoulder, elbow, 0.105 * scale, "skin",
                     f"{p}upper_arm_{side}", segments=7)
        builder.beam("lower_arm", elbow, wrist, 0.09 * scale, "skin",
                     f"{p}lower_arm_{side}", segments=7)
        builder.sphere("hand", (0.062 * scale, 0.055 * scale, 0.07 * scale), wrist,
                       "skin", f"{p}lower_arm_{side}", segments=7, rings=4)
        hip_x = 0.13 if rider else 0.09
        knee_x = 0.31 if rider else 0.11
        hip = (x + sign * hip_x * scale, y, pelvis_z)
        knee = (x + sign * knee_x * scale,
                y - (0.03 * scale if rider else 0.0), knee_z)
        ankle = (x + sign * (0.29 if rider else 0.11) * scale,
                 y - (0.23 if rider else 0.015) * scale, ankle_z)
        builder.beam("thigh", hip, knee, 0.125 * scale,
                     "red_cloth" if armor else "skin", f"{p}upper_leg_{side}", segments=7)
        builder.beam("calf", knee, ankle, 0.105 * scale, "skin",
                     f"{p}lower_leg_{side}", segments=7)
        builder.box("sandal", (0.105 * scale, 0.18 * scale, 0.055 * scale),
                    (ankle[0], ankle[1] - 0.045 * scale, ankle[2] - 0.035 * scale),
                    "dark_leather", f"{p}lower_leg_{side}")
        if armor and not rider:
            builder.cylinder("greave", 0.075 * scale, 0.25 * scale,
                             (ankle[0], ankle[1] - 0.008, ankle[2] + 0.13 * scale),
                             "bronze", f"{p}lower_leg_{side}", segments=8)

    if helmet:
        builder.sphere("helmet", (0.125 * scale, 0.11 * scale, 0.13 * scale),
                       (x, y, head_center + 0.035 * scale), "bronze", f"{p}head",
                       segments=9, rings=5)
        builder.box("helmet_cheek_l", (0.035 * scale, 0.055 * scale, 0.17 * scale),
                    (x - 0.09 * scale, y - 0.06 * scale, head_center - 0.03 * scale),
                    "bronze", f"{p}head")
        builder.box("helmet_cheek_r", (0.035 * scale, 0.055 * scale, 0.17 * scale),
                    (x + 0.09 * scale, y - 0.06 * scale, head_center - 0.03 * scale),
                    "bronze", f"{p}head")
        builder.box("crest_red", (0.09 * scale, 0.19 * scale, 0.18 * scale),
                    (x, y + 0.015 * scale, head_center + 0.205 * scale),
                    "red_cloth", f"{p}head")
        builder.box("crest_team", (0.035 * scale, 0.195 * scale, 0.20 * scale),
                    (x, y + 0.015 * scale, head_center + 0.215 * scale),
                    "blue_team_cloth", f"{p}head")


def create_unit(name: str, builder: MeshBuilder, bones: list[BoneDef], clips: list[ClipDef],
                pose_function) -> UnitAsset:
    collection = bpy.data.collections.new(f"unit_{name}")
    bpy.context.scene.collection.children.link(collection)
    armature = create_armature(name, collection, bones)
    mesh = create_skinned_mesh(name, collection, armature, builder)
    asset = UnitAsset(name, collection, armature, mesh, clips, pose_function)
    UNIT_ASSETS[name] = asset
    return asset


COMMON_CLIPS = [
    ClipDef("idle", 6.0, True, "Subtle breathing and weight shift."),
    ClipDef("move", 10.0, True, "In-place movement cycle."),
    ClipDef("attack", 12.0, False, "Primary weapon attack."),
    ClipDef("defend", 8.0, True, "Guard and braced defensive posture."),
]

WORKER_CLIPS = COMMON_CLIPS + [
    ClipDef("build", 12.0, True, "Kneeling chisel strikes against the ground."),
    ClipDef("berries", 9.0, True, "Alternating low reaches into the berry basket."),
    ClipDef("mine", 12.0, True, "Full overhead pickaxe swing."),
    ClipDef("farm", 10.0, True, "Low hoeing pull through the soil."),
    ClipDef("livestock", 8.0, True, "Upright crook guidance and calming hand gesture."),
    ClipDef("woodcut", 12.0, True, "Two-handed diagonal axe chop."),
]


def build_worker() -> UnitAsset:
    builder = MeshBuilder()
    bones = [BoneDef("root", (0.0, 0.0, 0.0), (0.0, 0.0, 0.15))]
    bones.extend(human_bones("", scale=1.05))
    bones.extend([
        BoneDef("pickaxe", (0.23, -0.10, 0.72), (0.23, -0.10, 0.92), "root"),
        BoneDef("chisel", (-0.17, -0.11, 0.47), (-0.17, -0.11, 0.62), "root"),
        BoneDef("basket", (-0.25, 0.02, 0.46), (-0.25, 0.02, 0.62), "root"),
        BoneDef("crook", (0.20, 0.09, 0.55), (0.20, 0.09, 0.85), "root"),
    ])
    add_human_geometry(builder, "", scale=1.05, cloth="linen")

    # Pickaxe/adze: the asymmetric head reads as a mining pick from either side.
    builder.beam("pick_handle", (0.23, -0.10, 0.39), (0.23, -0.10, 1.18),
                 0.045, "wood", "pickaxe", segments=7)
    builder.beam("pick_head", (-0.01, -0.10, 1.17), (0.47, -0.10, 1.17),
                 0.060, "iron", "pickaxe", segments=7)
    builder.cone("pick_point", 0.062, 0.18, (-0.09, -0.10, 1.17), "iron", "pickaxe",
                 segments=7, rotation=(0.0, pi * 0.5, 0.0))
    builder.box("pick_adze", (0.14, 0.09, 0.05), (0.50, -0.10, 1.17),
                "iron", "pickaxe", rotation=(0.0, 0.20, 0.0))

    # Short masonry chisel remains visible at the belt, then moves with its bone.
    builder.beam("chisel_grip", (-0.17, -0.11, 0.43), (-0.17, -0.11, 0.63),
                 0.038, "leather", "chisel", segments=7)
    builder.cone("chisel_tip", 0.034, 0.14, (-0.17, -0.11, 0.36), "iron", "chisel",
                 segments=7, rotation=(pi, 0.0, 0.0))

    # Woven berry basket and a few leaves make the gathering silhouette unique.
    builder.frustum("basket_body", (0.27, 0.22), (0.34, 0.28), 0.24,
                    (-0.26, 0.02, 0.40), "rope", "basket")
    builder.torus("basket_rim", 0.15, 0.018, (-0.26, 0.02, 0.52), "wood", "basket",
                  major_segments=10, minor_segments=4)
    builder.torus("basket_handle", 0.16, 0.014, (-0.26, 0.02, 0.55), "rope", "basket",
                  major_segments=10, minor_segments=4, rotation=(pi * 0.5, 0.0, 0.0))
    for dx, dy in ((-0.06, -0.03), (0.04, 0.02), (0.00, -0.06)):
        builder.sphere("berries", (0.035, 0.035, 0.035),
                       (-0.26 + dx, 0.02 + dy, 0.53), "red_cloth", "basket",
                       segments=6, rings=3)
        builder.sphere("berry_leaf", (0.045, 0.022, 0.018),
                       (-0.26 + dx + 0.02, 0.02 + dy, 0.56), "greenery", "basket",
                       segments=6, rings=3)

    # Shepherd crook is carried on the back outside the livestock clip.
    builder.beam("crook_staff", (0.20, 0.09, 0.23), (0.20, 0.09, 1.25),
                 0.035, "wood", "crook", segments=7)
    builder.torus("crook_hook", 0.10, 0.026, (0.11, 0.09, 1.25), "wood", "crook",
                  major_segments=10, minor_segments=4, rotation=(pi * 0.5, 0.0, 0.0))
    return create_unit("worker", builder, bones, WORKER_CLIPS, worker_pose)


def add_round_shield(builder: MeshBuilder, center, radius, bone) -> None:
    x, y, z = center
    builder.cylinder("shield_rim", radius, 0.075, center, "bronze", bone, segments=14,
                     rotation=(pi * 0.5, 0.0, 0.0))
    builder.cylinder("shield_face", radius * 0.83, 0.082, (x, y - 0.008, z),
                     "blue_team_cloth", bone, segments=14,
                     rotation=(pi * 0.5, 0.0, 0.0))
    builder.cylinder("shield_boss", radius * 0.20, 0.10, (x, y - 0.055, z),
                     "gold_trim", bone, segments=10,
                     rotation=(pi * 0.5, 0.0, 0.0))
    for step in range(8):
        angle = 2.0 * pi * step / 8
        inner = (x + cos(angle) * radius * 0.22, y - 0.101,
                 z + sin(angle) * radius * 0.22)
        outer = (x + cos(angle) * radius * 0.72, y - 0.101,
                 z + sin(angle) * radius * 0.72)
        builder.beam("shield_ray", inner, outer, 0.025, "gold_trim", bone,
                     round_beam=False)


def build_falangita() -> UnitAsset:
    builder = MeshBuilder()
    bones = [BoneDef("root", (0.0, 0.0, 0.0), (0.0, 0.0, 0.16))]
    bones.extend(human_bones("", scale=1.08))
    bones.extend([
        BoneDef("weapon", (0.27, -0.07, 0.45), (0.27, -0.07, 0.75), "root"),
        BoneDef("shield", (-0.24, -0.09, 0.66), (-0.24, -0.09, 0.90), "root"),
    ])
    add_human_geometry(builder, "", scale=1.08, armor=True, helmet=True,
                       cloth="red_cloth")
    # Linen shoulder straps and leather baldric reproduce the reference's layers.
    builder.box("strap_l", (0.065, 0.035, 0.43), (-0.095, -0.125, 0.88),
                "linen", "torso", rotation=(0.0, -0.20, -0.18))
    builder.box("strap_r", (0.065, 0.035, 0.43), (0.095, -0.125, 0.88),
                "linen", "torso", rotation=(0.0, 0.20, 0.18))
    builder.box("baldric", (0.045, 0.035, 0.58), (0.02, -0.15, 0.82),
                "leather", "torso", rotation=(0.0, -0.54, 0.0))

    # A 2.75-unit sarissa remains tall in idle and lowers during the attack.
    builder.beam("sarissa", (0.27, -0.07, 0.03), (0.27, -0.07, 2.63),
                 0.040, "wood", "weapon", segments=8)
    builder.cone("sarissa_tip", 0.065, 0.26, (0.27, -0.07, 2.75),
                 "iron", "weapon", segments=8)
    builder.cylinder("sarissa_butt", 0.048, 0.16, (0.27, -0.07, -0.03),
                     "bronze", "weapon", segments=8)
    add_round_shield(builder, (-0.25, -0.14, 0.72), 0.31, "shield")
    return create_unit("falangita", builder, bones, COMMON_CLIPS, falangita_pose)


def add_iron_bracket(builder: MeshBuilder, location, size, bone="engine") -> None:
    builder.box("iron_bracket", size, location, "iron", bone)
    x, y, z = location
    for dx in (-size[0] * 0.32, size[0] * 0.32):
        builder.sphere("rivet", (0.026, 0.026, 0.018),
                       (x + dx, y - size[1] * 0.52, z), "iron", bone,
                       segments=6, rings=3)


def build_ossibeles() -> UnitAsset:
    builder = MeshBuilder()
    bones = [
        BoneDef("root", (0.0, 0.0, 0.0), (0.0, 0.0, 0.16)),
        BoneDef("engine", (0.0, 0.0, 0.10), (0.0, 0.0, 0.75), "root"),
        BoneDef("torsion_l", (-0.34, -0.04, 0.61), (-0.34, -0.04, 0.90), "engine"),
        BoneDef("torsion_r", (0.34, -0.04, 0.61), (0.34, -0.04, 0.90), "engine"),
        BoneDef("slider", (0.0, -0.24, 0.74), (0.0, -0.54, 0.74), "engine"),
    ]
    bones.extend(human_bones("crew_l", (-0.80, -0.03, 0.0), 0.91))
    bones.extend(human_bones("crew_r", (0.80, -0.03, 0.0), 0.91))

    # Wide wooden base and tripod support.
    for x in (-0.48, 0.48):
        builder.box("base_runner", (0.24, 1.18, 0.15), (x, 0.05, 0.09),
                    "wood", "engine")
        add_iron_bracket(builder, (x, -0.38, 0.14), (0.27, 0.20, 0.12))
        add_iron_bracket(builder, (x, 0.42, 0.14), (0.27, 0.20, 0.12))
    builder.box("base_cross_front", (1.32, 0.18, 0.15), (0.0, -0.43, 0.11),
                "wood", "engine")
    builder.box("base_cross_back", (1.32, 0.18, 0.15), (0.0, 0.48, 0.11),
                "wood", "engine")
    builder.beam("tripod_l", (-0.50, 0.38, 0.16), (-0.14, 0.0, 0.74),
                 0.11, "wood", "engine", round_beam=False)
    builder.beam("tripod_r", (0.50, 0.38, 0.16), (0.14, 0.0, 0.74),
                 0.11, "wood", "engine", round_beam=False)
    builder.box("central_post", (0.22, 0.20, 0.76), (0.0, 0.04, 0.50),
                "wood", "engine")
    add_iron_bracket(builder, (0.0, -0.075, 0.44), (0.28, 0.09, 0.14))

    # Torsion frame, rope skeins and throwing arms.
    builder.box("top_crossbar", (1.08, 0.22, 0.16), (0.0, -0.01, 0.95),
                "wood", "engine")
    builder.box("lower_crossbar", (1.02, 0.22, 0.15), (0.0, -0.01, 0.58),
                "wood", "engine")
    for side, sign, bone in (("l", -1.0, "torsion_l"), ("r", 1.0, "torsion_r")):
        x = sign * 0.34
        builder.cylinder(f"spool_{side}", 0.14, 0.34, (x, -0.01, 0.77),
                         "rope", bone, segments=10)
        for level in (0.63, 0.70, 0.77, 0.84, 0.91):
            builder.torus(f"rope_{side}", 0.145, 0.028, (x, -0.01, level),
                          "rope", bone, major_segments=10, minor_segments=4)
        builder.beam(f"throw_arm_{side}", (x, -0.06, 0.77),
                     (sign * 0.08, -0.47, 0.77), 0.085, "wood", bone,
                     round_beam=False)
        add_iron_bracket(builder, (x, -0.12, 0.95), (0.18, 0.10, 0.10), bone)

    # Sliding rail and loaded bolt face toward Blender -Y / runtime +Z.
    builder.box("slider_rail", (0.16, 1.18, 0.13), (0.0, -0.29, 0.76),
                "dark_leather", "slider")
    builder.beam("bolt_shaft", (0.0, 0.02, 0.86), (0.0, -0.91, 0.86),
                 0.045, "wood", "slider", segments=8)
    builder.cone("bolt_tip", 0.08, 0.22, (0.0, -1.01, 0.86), "iron", "slider",
                 segments=8, rotation=(pi * 0.5, 0.0, 0.0))
    builder.box("bolt_fletching", (0.16, 0.12, 0.04), (0.0, -0.01, 0.86),
                "red_cloth", "slider", rotation=(0.0, 0.0, pi * 0.25))

    # Crew are lighter, blue-edged linen workers, posed on either side.
    add_human_geometry(builder, "crew_l", (-0.80, -0.03, 0.0), 0.91, cloth="linen")
    add_human_geometry(builder, "crew_r", (0.80, -0.03, 0.0), 0.91, cloth="linen")
    for x, prefix in ((-0.80, "crew_l"), (0.80, "crew_r")):
        builder.box("crew_sash", (0.045, 0.03, 0.45), (x, -0.115, 0.69),
                    "blue_team_cloth", f"{prefix}_torso",
                    rotation=(0.0, -0.50 if x < 0 else 0.50, 0.0))
    return create_unit("ossibeles", builder, bones, COMMON_CLIPS, ossibeles_pose)


def build_hipparchos() -> UnitAsset:
    builder = MeshBuilder()
    bones = [
        BoneDef("root", (0.0, 0.0, 0.0), (0.0, 0.0, 0.18)),
        BoneDef("horse_body", (0.0, 0.05, 0.74), (0.0, 0.05, 1.02), "root"),
        BoneDef("horse_neck", (0.0, -0.40, 0.96), (0.0, -0.64, 1.25), "horse_body"),
        BoneDef("horse_head", (0.0, -0.64, 1.25), (0.0, -0.80, 1.39), "horse_neck"),
        BoneDef("tail", (0.0, 0.56, 0.95), (0.0, 0.81, 0.68), "horse_body"),
    ]
    for label, x, y in (("fl", -0.19, -0.34), ("fr", 0.19, -0.34),
                        ("bl", -0.20, 0.36), ("br", 0.20, 0.36)):
        bones.extend([
            BoneDef(f"horse_upper_{label}", (x, y, 0.77), (x, y, 0.40), "horse_body"),
            BoneDef(f"horse_lower_{label}", (x, y, 0.40), (x, y - 0.02, 0.08),
                    f"horse_upper_{label}"),
        ])
    bones.extend(human_bones("rider", scale=0.90, parent="horse_body", rider=True))
    bones.extend([
        BoneDef("rider_weapon", (0.23, -0.08, 1.23), (0.23, -0.08, 1.55),
                "horse_body"),
        BoneDef("rider_shield", (-0.20, -0.10, 1.48), (-0.20, -0.10, 1.72),
                "horse_body"),
    ])

    # Horse, white blaze/socks and dark mane follow the reference directly.
    builder.sphere("horse_body", (0.34, 0.60, 0.34), (0.0, 0.05, 0.82),
                   "horse_black", "horse_body", segments=10, rings=6)
    builder.sphere("horse_chest", (0.31, 0.31, 0.39), (0.0, -0.38, 0.88),
                   "horse_black", "horse_body", segments=9, rings=5)
    builder.beam("horse_neck", (0.0, -0.39, 0.91), (0.0, -0.64, 1.27),
                 0.28, "horse_black", "horse_neck", segments=9)
    builder.sphere("horse_head", (0.19, 0.29, 0.24), (0.0, -0.73, 1.34),
                   "horse_black", "horse_head", segments=9, rings=5,
                   rotation=(0.22, 0.0, 0.0))
    builder.sphere("horse_muzzle", (0.16, 0.22, 0.14), (0.0, -0.91, 1.26),
                   "horse_black", "horse_head", segments=8, rings=4)
    builder.box("white_blaze", (0.075, 0.032, 0.29), (0.0, -0.935, 1.39),
                "horse_white", "horse_head", rotation=(-0.18, 0.0, 0.0))
    for sign in (-1.0, 1.0):
        builder.cone("ear", 0.065, 0.22, (sign * 0.09, -0.69, 1.61),
                     "horse_black", "horse_head", segments=7,
                     rotation=(-0.12, sign * 0.10, 0.0))
    for index in range(5):
        builder.box("mane", (0.07, 0.12, 0.19),
                    (0.0, -0.40 - index * 0.065, 1.13 + index * 0.06),
                    "hair", "horse_neck", rotation=(-0.35, 0.0, 0.0))
    builder.beam("tail_core", (0.0, 0.52, 0.96), (0.0, 0.78, 0.56),
                 0.12, "hair", "tail", segments=8)
    builder.sphere("tail_end", (0.13, 0.15, 0.27), (0.0, 0.80, 0.43),
                   "hair", "tail", segments=8, rings=5)

    for label, x, y in (("fl", -0.19, -0.34), ("fr", 0.19, -0.34),
                        ("bl", -0.20, 0.36), ("br", 0.20, 0.36)):
        upper_material = "horse_black"
        builder.beam("horse_upper_leg", (x, y, 0.77), (x, y, 0.40), 0.13,
                     upper_material, f"horse_upper_{label}", segments=8)
        lower_material = "horse_white" if label in ("fl", "br") else "horse_black"
        builder.beam("horse_lower_leg", (x, y, 0.40), (x, y - 0.02, 0.08), 0.09,
                     lower_material, f"horse_lower_{label}", segments=8)
        builder.box("hoof", (0.13, 0.20, 0.09), (x, y - 0.06, 0.045),
                    "dark_leather", f"horse_lower_{label}")

    # Blue caparison and gold trim provide a large, readable team-color area.
    builder.frustum("caparison", (0.70, 0.95), (0.61, 0.80), 0.34,
                    (0.0, 0.04, 0.88), "blue_team_cloth", "horse_body")
    for x in (-0.34, 0.34):
        builder.box("caparison_trim", (0.045, 0.86, 0.34), (x, 0.05, 0.77),
                    "gold_trim", "horse_body")
    builder.box("saddle", (0.41, 0.36, 0.10), (0.0, 0.0, 1.17),
                "leather", "horse_body")
    builder.beam("bridle_l", (-0.12, -0.89, 1.34), (-0.12, -0.54, 1.13),
                 0.025, "gold_trim", "horse_head", segments=6)
    builder.beam("bridle_r", (0.12, -0.89, 1.34), (0.12, -0.54, 1.13),
                 0.025, "gold_trim", "horse_head", segments=6)

    add_human_geometry(builder, "rider", scale=0.90, armor=True, helmet=True,
                       rider=True, cloth="red_cloth")
    builder.frustum("rider_cape", (0.36, 0.06), (0.25, 0.04), 0.62,
                    (0.0, 0.13, 1.58), "linen", "rider_torso",
                    rotation=(-0.12, 0.0, 0.0))
    builder.beam("cavalry_spear", (0.24, -0.08, 0.66), (0.24, -0.08, 2.54),
                 0.038, "wood", "rider_weapon", segments=8)
    builder.cone("cavalry_spear_tip", 0.06, 0.24, (0.24, -0.08, 2.66),
                 "iron", "rider_weapon", segments=8)
    add_round_shield(builder, (-0.23, -0.12, 1.55), 0.23, "rider_shield")
    return create_unit("hipparchos", builder, bones, COMMON_CLIPS, hipparchos_pose)


PoseMap = dict[str, tuple[tuple[float, float, float], tuple[float, float, float]]]


def pose_value(rotation=(0.0, 0.0, 0.0), location=(0.0, 0.0, 0.0)):
    return (tuple(rotation), tuple(location))


def vertical_bone_shift(dx: float, dy: float, dz: float) -> tuple[float, float, float]:
    """Convert an armature-space offset for a vertical edit bone to pose-local."""
    return (dx, dz, -dy)


def human_cycle_pose(prefix: str, phase: float, stride=0.55, arm_swing=0.36) -> PoseMap:
    p = f"{prefix}_" if prefix else ""
    wave = sin(phase * 2.0 * pi)
    lift = max(0.0, sin(phase * 2.0 * pi))
    return {
        f"{p}upper_leg_l": pose_value((stride * wave, 0.0, 0.0)),
        f"{p}upper_leg_r": pose_value((-stride * wave, 0.0, 0.0)),
        f"{p}lower_leg_l": pose_value((-0.42 * lift, 0.0, 0.0)),
        f"{p}lower_leg_r": pose_value((-0.42 * max(0.0, -wave), 0.0, 0.0)),
        f"{p}upper_arm_l": pose_value((-arm_swing * wave, 0.0, 0.0)),
        f"{p}upper_arm_r": pose_value((arm_swing * wave, 0.0, 0.0)),
        f"{p}torso": pose_value((0.03 * sin(phase * 4.0 * pi), 0.0, -0.04 * wave)),
    }


def hide_worker_tools(pose: PoseMap, keep: set[str]) -> None:
    hidden = vertical_bone_shift(0.0, 0.0, -1.65)
    for name in ("pickaxe", "chisel", "basket", "crook"):
        if name not in keep:
            pose[name] = pose_value(location=hidden)


def worker_pose(clip: str, phase: float) -> PoseMap:
    wave = sin(phase * 2.0 * pi)
    pulse = 0.5 - 0.5 * cos(phase * 2.0 * pi)
    pose: PoseMap = {}
    if clip == "idle":
        pose.update({
            "torso": pose_value((0.025 * wave, 0.0, 0.02 * wave)),
            "head": pose_value((-0.02 * wave, 0.0, -0.03 * wave)),
            "upper_arm_r": pose_value((0.14, 0.0, -0.08)),
            "pickaxe": pose_value((0.15, 0.0, 0.18)),
        })
        return pose
    if clip == "move":
        pose.update(human_cycle_pose("", phase, 0.62, 0.40))
        pose["pickaxe"] = pose_value((0.12, 0.0, 0.15))
        pose["basket"] = pose_value((0.0, 0.0, 0.08 * wave))
        return pose
    if clip in ("attack", "woodcut"):
        chop = 0.25 + 1.35 * pulse
        pose.update({
            "torso": pose_value((0.18 + 0.20 * pulse, 0.0, 0.18 * wave)),
            "upper_arm_l": pose_value((0.65 + 0.85 * pulse, -0.18, -0.16)),
            "lower_arm_l": pose_value((-0.50 + 0.35 * pulse, 0.0, 0.0)),
            "upper_arm_r": pose_value((0.70 + 0.90 * pulse, 0.15, 0.16)),
            "lower_arm_r": pose_value((-0.55 + 0.30 * pulse, 0.0, 0.0)),
            "upper_leg_l": pose_value((0.16, 0.0, -0.10)),
            "upper_leg_r": pose_value((-0.12, 0.0, 0.10)),
            "pickaxe": pose_value((chop, 0.0, 0.42 * wave),
                                   vertical_bone_shift(-0.13, -0.20, 0.68)),
        })
        hide_worker_tools(pose, {"pickaxe"})
        return pose
    if clip == "defend":
        pose.update({
            "torso": pose_value((0.28, 0.0, 0.0)),
            "head": pose_value((-0.14, 0.0, 0.0)),
            "upper_arm_l": pose_value((1.05, -0.25, -0.45)),
            "lower_arm_l": pose_value((-0.82, 0.0, 0.0)),
            "upper_arm_r": pose_value((0.88, 0.22, 0.44)),
            "lower_arm_r": pose_value((-0.70, 0.0, 0.0)),
            "upper_leg_l": pose_value((0.30, 0.0, 0.0)),
            "upper_leg_r": pose_value((-0.25, 0.0, 0.0)),
            "pickaxe": pose_value((0.95, 0.0, 0.0),
                                   vertical_bone_shift(-0.10, -0.24, 0.05)),
        })
        hide_worker_tools(pose, {"pickaxe"})
        return pose
    if clip == "build":
        strike = 0.45 + 0.75 * pulse
        pose.update({
            "pelvis": pose_value((0.18, 0.0, 0.0)),
            "torso": pose_value((0.58, 0.0, 0.05 * wave)),
            "head": pose_value((-0.28, 0.0, 0.0)),
            "upper_leg_l": pose_value((0.72, 0.0, -0.12)),
            "lower_leg_l": pose_value((-1.05, 0.0, 0.0)),
            "upper_leg_r": pose_value((-0.42, 0.0, 0.10)),
            "lower_leg_r": pose_value((0.55, 0.0, 0.0)),
            "upper_arm_l": pose_value((1.12, -0.10, -0.22)),
            "lower_arm_l": pose_value((-0.62, 0.0, 0.0)),
            "upper_arm_r": pose_value((0.78 + 0.85 * pulse, 0.15, 0.20)),
            "lower_arm_r": pose_value((-0.50 + 0.42 * pulse, 0.0, 0.0)),
            "pickaxe": pose_value((strike, 0.0, 0.08 * wave),
                                   vertical_bone_shift(-0.18, -0.30, 0.60)),
            "chisel": pose_value((0.92, 0.0, -0.08),
                                  vertical_bone_shift(0.08, -0.31, -0.22)),
        })
        hide_worker_tools(pose, {"pickaxe", "chisel"})
        return pose
    if clip == "berries":
        reach = 0.35 + 0.40 * (0.5 + 0.5 * wave)
        pose.update({
            "pelvis": pose_value((0.24, 0.0, 0.0)),
            "torso": pose_value((0.58, 0.0, -0.10 * wave)),
            "head": pose_value((-0.25, 0.0, 0.12 * wave)),
            "upper_leg_l": pose_value((0.62, 0.0, -0.12)),
            "lower_leg_l": pose_value((-0.72, 0.0, 0.0)),
            "upper_leg_r": pose_value((-0.46, 0.0, 0.12)),
            "lower_leg_r": pose_value((0.55, 0.0, 0.0)),
            "upper_arm_l": pose_value((reach, -0.25, -0.28)),
            "lower_arm_l": pose_value((-0.35, 0.0, 0.0)),
            "upper_arm_r": pose_value((1.10 - reach * 0.35, 0.18, 0.30)),
            "lower_arm_r": pose_value((-0.70, 0.0, 0.0)),
            "basket": pose_value((0.0, 0.0, -0.10 * wave),
                                  vertical_bone_shift(0.22, -0.34, -0.22)),
        })
        hide_worker_tools(pose, {"basket"})
        return pose
    if clip == "mine":
        swing = -0.30 + 2.00 * pulse
        pose.update({
            "torso": pose_value((0.14 + 0.30 * pulse, 0.0, 0.04 * wave)),
            "head": pose_value((-0.10 - 0.18 * pulse, 0.0, 0.0)),
            "upper_arm_l": pose_value((-0.45 + 1.85 * pulse, -0.12, -0.14)),
            "lower_arm_l": pose_value((-0.30 - 0.45 * (1.0 - pulse), 0.0, 0.0)),
            "upper_arm_r": pose_value((-0.38 + 1.92 * pulse, 0.12, 0.14)),
            "lower_arm_r": pose_value((-0.35 - 0.40 * (1.0 - pulse), 0.0, 0.0)),
            "upper_leg_l": pose_value((0.15, 0.0, -0.10)),
            "upper_leg_r": pose_value((-0.12, 0.0, 0.10)),
            "pickaxe": pose_value((swing, 0.0, 0.05 * wave),
                                   vertical_bone_shift(-0.12, -0.20, 0.78)),
        })
        hide_worker_tools(pose, {"pickaxe"})
        return pose
    if clip == "farm":
        pull = 0.5 + 0.5 * wave
        pose.update({
            "torso": pose_value((0.58, 0.0, 0.16 * wave)),
            "head": pose_value((-0.28, 0.0, -0.12 * wave)),
            "upper_leg_l": pose_value((0.38, 0.0, -0.08)),
            "upper_leg_r": pose_value((-0.30, 0.0, 0.08)),
            "upper_arm_l": pose_value((0.92 + 0.30 * pull, -0.14, -0.22)),
            "lower_arm_l": pose_value((-0.58, 0.0, 0.0)),
            "upper_arm_r": pose_value((1.00 + 0.24 * pull, 0.12, 0.24)),
            "lower_arm_r": pose_value((-0.50, 0.0, 0.0)),
            "pickaxe": pose_value((1.18, 0.0, 0.45 * wave),
                                   vertical_bone_shift(-0.10, -0.31, 0.30)),
        })
        hide_worker_tools(pose, {"pickaxe"})
        return pose
    if clip == "livestock":
        pose.update({
            "torso": pose_value((0.03, 0.0, -0.12 * wave)),
            "head": pose_value((0.0, 0.0, 0.20 * wave)),
            "upper_arm_l": pose_value((0.28, -0.26, -0.40)),
            "lower_arm_l": pose_value((-0.42, 0.0, 0.0)),
            "upper_arm_r": pose_value((0.45 + 0.35 * pulse, 0.35, 0.55)),
            "lower_arm_r": pose_value((-0.62 + 0.18 * pulse, 0.0, 0.0)),
            "crook": pose_value((0.10, 0.0, -0.12),
                                 vertical_bone_shift(-0.38, -0.18, 0.02)),
        })
        hide_worker_tools(pose, {"crook"})
        return pose
    return pose


def falangita_pose(clip: str, phase: float) -> PoseMap:
    wave = sin(phase * 2.0 * pi)
    pulse = 0.5 - 0.5 * cos(phase * 2.0 * pi)
    if clip == "idle":
        return {
            "torso": pose_value((0.015 * wave, 0.0, 0.0)),
            "head": pose_value((0.0, 0.0, 0.04 * wave)),
            "weapon": pose_value((0.04 * wave, 0.0, 0.0)),
            "shield": pose_value((0.0, 0.0, -0.03 * wave)),
        }
    if clip == "move":
        pose = human_cycle_pose("", phase, 0.42, 0.20)
        pose["weapon"] = pose_value((0.08 + 0.04 * wave, 0.0, 0.0))
        pose["shield"] = pose_value((0.06, 0.0, -0.08 * wave))
        return pose
    if clip == "attack":
        return {
            "torso": pose_value((0.16 + 0.18 * pulse, 0.0, 0.06 * wave)),
            "upper_leg_l": pose_value((0.38, 0.0, -0.08)),
            "upper_leg_r": pose_value((-0.32, 0.0, 0.08)),
            "upper_arm_r": pose_value((0.90 + 0.40 * pulse, 0.12, 0.12)),
            "lower_arm_r": pose_value((-0.55 + 0.25 * pulse, 0.0, 0.0)),
            "weapon": pose_value((0.12 + 1.12 * pulse, 0.0, 0.05 * wave),
                                 vertical_bone_shift(-0.02, -0.10, 0.34 * pulse)),
            "shield": pose_value((0.14, 0.0, -0.15)),
        }
    if clip == "defend":
        return {
            "pelvis": pose_value((0.14, 0.0, 0.0)),
            "torso": pose_value((0.22, 0.0, 0.0)),
            "head": pose_value((-0.12, 0.0, 0.0)),
            "upper_leg_l": pose_value((0.46, 0.0, -0.10)),
            "upper_leg_r": pose_value((-0.34, 0.0, 0.10)),
            "upper_arm_l": pose_value((0.82, -0.18, -0.38)),
            "lower_arm_l": pose_value((-0.62, 0.0, 0.0)),
            "shield": pose_value((0.25, 0.0, -0.08),
                                 vertical_bone_shift(0.08, -0.22, 0.07)),
            "weapon": pose_value((0.38, 0.0, 0.0)),
        }
    return {}


def crew_pose(prefix: str, phase: float, pull: float, mirror: float) -> PoseMap:
    p = f"{prefix}_"
    sway = sin(phase * 2.0 * pi)
    return {
        f"{p}torso": pose_value((0.30 + pull * 0.35, 0.0, mirror * 0.12 * sway)),
        f"{p}head": pose_value((-0.18, 0.0, -mirror * 0.08 * sway)),
        f"{p}upper_arm_l": pose_value((0.82 + 0.48 * pull, -0.10, -0.30)),
        f"{p}lower_arm_l": pose_value((-0.54 + 0.16 * pull, 0.0, 0.0)),
        f"{p}upper_arm_r": pose_value((0.84 + 0.45 * pull, 0.10, 0.30)),
        f"{p}lower_arm_r": pose_value((-0.56 + 0.18 * pull, 0.0, 0.0)),
        f"{p}upper_leg_l": pose_value((0.26, 0.0, -0.08)),
        f"{p}upper_leg_r": pose_value((-0.22, 0.0, 0.08)),
    }


def ossibeles_pose(clip: str, phase: float) -> PoseMap:
    wave = sin(phase * 2.0 * pi)
    pulse = 0.5 - 0.5 * cos(phase * 2.0 * pi)
    if clip == "idle":
        pose = crew_pose("crew_l", phase, 0.05, -1.0)
        pose.update(crew_pose("crew_r", phase + 0.15, 0.05, 1.0))
        pose["torsion_l"] = pose_value((0.0, 0.0, 0.025 * wave))
        pose["torsion_r"] = pose_value((0.0, 0.0, -0.025 * wave))
        return pose
    if clip == "move":
        pose = human_cycle_pose("crew_l", phase, 0.45, 0.24)
        pose.update(human_cycle_pose("crew_r", phase + 0.5, 0.45, 0.24))
        pose["engine"] = pose_value((0.018 * wave, 0.0, 0.02 * wave))
        return pose
    if clip == "attack":
        pose = crew_pose("crew_l", phase, pulse, -1.0)
        pose.update(crew_pose("crew_r", phase, pulse, 1.0))
        pose["torsion_l"] = pose_value((0.0, 0.0, -0.48 * pulse))
        pose["torsion_r"] = pose_value((0.0, 0.0, 0.48 * pulse))
        pose["slider"] = pose_value(location=(0.0, 0.24 * pulse, 0.0))
        return pose
    if clip == "defend":
        pose = crew_pose("crew_l", phase, 0.35, -1.0)
        pose.update(crew_pose("crew_r", phase + 0.5, 0.35, 1.0))
        pose["crew_l_pelvis"] = pose_value((0.18, 0.0, 0.0))
        pose["crew_r_pelvis"] = pose_value((0.18, 0.0, 0.0))
        pose["engine"] = pose_value((0.05, 0.0, 0.0))
        return pose
    return {}


def hipparchos_pose(clip: str, phase: float) -> PoseMap:
    wave = sin(phase * 2.0 * pi)
    pulse = 0.5 - 0.5 * cos(phase * 2.0 * pi)
    if clip == "idle":
        return {
            "horse_neck": pose_value((0.08 + 0.05 * wave, 0.0, 0.0)),
            "horse_head": pose_value((-0.10 + 0.06 * wave, 0.0, 0.08 * wave)),
            "tail": pose_value((0.0, 0.0, 0.20 * wave)),
            "rider_torso": pose_value((0.018 * wave, 0.0, 0.0)),
            "rider_head": pose_value((-0.02 * wave, 0.0, -0.04 * wave)),
            "rider_weapon": pose_value((0.05, 0.0, 0.0)),
        }
    if clip == "move":
        pose: PoseMap = {
            "horse_body": pose_value((0.05 * sin(phase * 4.0 * pi), 0.0, 0.0)),
            "horse_neck": pose_value((0.16 + 0.10 * wave, 0.0, 0.0)),
            "horse_head": pose_value((-0.14 - 0.08 * wave, 0.0, 0.0)),
            "tail": pose_value((0.0, 0.0, 0.28 * wave)),
            "rider_torso": pose_value((-0.05 * sin(phase * 4.0 * pi), 0.0, 0.0)),
        }
        for label, offset in (("fl", 0.0), ("br", 0.0), ("fr", 0.5), ("bl", 0.5)):
            leg_wave = sin((phase + offset) * 2.0 * pi)
            pose[f"horse_upper_{label}"] = pose_value((0.58 * leg_wave, 0.0, 0.0))
            pose[f"horse_lower_{label}"] = pose_value((-0.48 * max(0.0, leg_wave), 0.0, 0.0))
        return pose
    if clip == "attack":
        return {
            "horse_neck": pose_value((0.30 * pulse, 0.0, 0.0)),
            "horse_head": pose_value((-0.18 * pulse, 0.0, 0.0)),
            "rider_torso": pose_value((0.20 + 0.28 * pulse, 0.0, 0.08 * wave)),
            "rider_upper_arm_r": pose_value((0.72 + 0.58 * pulse, 0.12, 0.16)),
            "rider_lower_arm_r": pose_value((-0.44 + 0.24 * pulse, 0.0, 0.0)),
            "rider_weapon": pose_value((0.10 + 1.05 * pulse, 0.0, 0.04 * wave),
                                       vertical_bone_shift(-0.03, -0.13, 0.30 * pulse)),
            "rider_shield": pose_value((0.18, 0.0, -0.12)),
        }
    if clip == "defend":
        return {
            "horse_neck": pose_value((-0.08, 0.0, 0.0)),
            "horse_head": pose_value((0.14, 0.0, 0.0)),
            "rider_torso": pose_value((-0.05, 0.0, 0.0)),
            "rider_upper_arm_l": pose_value((0.88, -0.20, -0.38)),
            "rider_lower_arm_l": pose_value((-0.66, 0.0, 0.0)),
            "rider_shield": pose_value((0.34, 0.0, -0.10),
                                       vertical_bone_shift(0.05, -0.19, 0.10)),
            "rider_weapon": pose_value((0.44, 0.0, 0.0)),
        }
    return {}


def reset_pose(armature: bpy.types.Object) -> None:
    for bone in armature.pose.bones:
        bone.matrix_basis.identity()
        bone.rotation_mode = "XYZ"
        bone.rotation_euler = (0.0, 0.0, 0.0)
        bone.location = (0.0, 0.0, 0.0)


def apply_pose(armature: bpy.types.Object, pose: PoseMap) -> None:
    reset_pose(armature)
    for bone_name, (rotation, location) in pose.items():
        bone = armature.pose.bones.get(bone_name)
        if bone is None:
            raise KeyError(f"Pose references missing bone {bone_name} on {armature.name}")
        bone.rotation_euler = rotation
        bone.location = location


def create_actions(asset: UnitAsset) -> None:
    armature = asset.armature
    armature.animation_data_create()
    for clip in asset.clips:
        action = bpy.data.actions.new(f"{asset.name}_{clip.name}")
        action.use_fake_user = True
        action["unit"] = asset.name
        action["clip"] = clip.name
        action["fps"] = clip.fps
        action["loop"] = clip.loop
        armature.animation_data.action = action
        for frame_index in range(FRAMES_PER_CLIP):
            frame = frame_index + 1
            phase = frame_index / FRAMES_PER_CLIP
            bpy.context.scene.frame_set(frame)
            apply_pose(armature, asset.pose_function(clip.name, phase))
            for bone in armature.pose.bones:
                bone.keyframe_insert(data_path="rotation_euler", frame=frame, group=bone.name)
                bone.keyframe_insert(data_path="location", frame=frame, group=bone.name)
        asset.actions[clip.name] = action
    armature.animation_data.action = asset.actions["idle"]
    bpy.context.scene.frame_set(1)


def runtime_vector(vector: Vector) -> tuple[float, float, float]:
    """Blender Z-up/front -Y to Metal Y-up/front +Z."""
    return (vector.x, vector.z, -vector.y)


def sample_unit(asset: UnitAsset, clip_name: str, frame_index: int):
    asset.armature.animation_data.action = asset.actions[clip_name]
    bpy.context.scene.frame_set(frame_index + 1)
    bpy.context.view_layer.update()
    depsgraph = bpy.context.evaluated_depsgraph_get()
    evaluated = asset.mesh.evaluated_get(depsgraph)
    mesh = evaluated.to_mesh(preserve_all_data_layers=True, depsgraph=depsgraph)
    mesh.calc_loop_triangles()
    uv_data = mesh.uv_layers.active.data
    world = evaluated.matrix_world
    normal_matrix = world.to_3x3().inverted().transposed()
    vertices = []
    for triangle in mesh.loop_triangles:
        polygon = mesh.polygons[triangle.polygon_index]
        material = mesh.materials[polygon.material_index]
        material_name = material.name.removeprefix("diadochi_unit_")
        team_mask = float(material.get("team_mask", 0.0))
        for loop_index in triangle.loops:
            vertex_index = mesh.loops[loop_index].vertex_index
            vertex = mesh.vertices[vertex_index]
            position = world @ vertex.co
            source_normal = vertex.normal if polygon.use_smooth else polygon.normal
            normal = (normal_matrix @ source_normal).normalized()
            px, py, pz = runtime_vector(position)
            nx, ny, nz = runtime_vector(normal)
            uv = uv_data[loop_index].uv
            vertices.append((
                px, py, pz, 1.0,
                nx, ny, nz, team_mask,
                float(uv.x), float(uv.y), 0.0, 0.0,
                material_name,
            ))
    evaluated.to_mesh_clear()
    return vertices


def write_mtl() -> Path:
    path = MODEL_DIR / "diadochi-unit-materials.mtl"
    lines = ["# Project-owned Diadochi unit materials; shared 4x4 atlas.\n"]
    for name in ATLAS_CELLS:
        metal = 0.9 if name in ("bronze", "iron", "gold_trim") else 0.0
        rough = 0.35 if metal else 0.78
        lines.extend([
            f"newmtl diadochi_unit_{name}\n",
            "Ka 0.080 0.080 0.080\n",
            "Kd 0.800 0.800 0.800\n",
            f"Pr {rough:.3f}\n",
            f"Pm {metal:.3f}\n",
            f"# teamMask {1 if name in TEAM_MASK_MATERIALS else 0}\n",
            f"map_Kd ../../Textures/{ATLAS_PATH.name}\n",
            f"map_Bump ../../Textures/{NORMAL_PATH.name}\n",
            f"map_Pr ../../Textures/{ORM_PATH.name}\n\n",
        ])
    path.write_text("".join(lines), encoding="utf-8")
    return path


def write_static_obj(asset: UnitAsset, vertices) -> Path:
    path = MODEL_DIR / f"{asset.name}.obj"
    with path.open("w", encoding="utf-8") as handle:
        handle.write("# Static idle frame generated from the animated source.\n")
        handle.write("mtllib diadochi-unit-materials.mtl\n")
        handle.write(f"o {asset.name}\n")
        for vertex in vertices:
            handle.write(f"v {vertex[0]:.6f} {vertex[1]:.6f} {vertex[2]:.6f}\n")
        for vertex in vertices:
            handle.write(f"vt {vertex[8]:.6f} {vertex[9]:.6f}\n")
        for vertex in vertices:
            handle.write(f"vn {vertex[4]:.6f} {vertex[5]:.6f} {vertex[6]:.6f}\n")
        active_material = None
        for index in range(0, len(vertices), 3):
            material = vertices[index][12]
            if material != active_material:
                handle.write(f"usemtl diadochi_unit_{material}\n")
                active_material = material
            a, b, c = index + 1, index + 2, index + 3
            handle.write(f"f {a}/{a}/{a} {b}/{b}/{b} {c}/{c}/{c}\n")
    return path


def write_unitmesh(asset: UnitAsset, output_name: str | None = None,
                   write_obj: bool = True) -> dict[str, object]:
    output_name = output_name or asset.name
    first_sample = sample_unit(asset, "idle", 0)
    vertex_count = len(first_sample)
    clip_count = len(asset.clips)
    frame_count = clip_count * FRAMES_PER_CLIP
    path = MODEL_DIR / f"{output_name}.unitmesh"
    minimum = [float("inf")] * 3
    maximum = [float("-inf")] * 3
    team_vertices = 0
    clip_records = []
    first_frame = 0

    with path.open("wb") as handle:
        handle.write(FORMAT_MAGIC)
        handle.write(struct.pack("<IIII", FORMAT_VERSION, vertex_count,
                                 frame_count, clip_count))
        for clip in asset.clips:
            encoded = clip.name.encode("utf-8")
            if len(encoded) >= 32:
                raise ValueError(f"Clip name too long: {clip.name}")
            handle.write(struct.pack("<32sIIf", encoded, first_frame,
                                     FRAMES_PER_CLIP, clip.fps))
            clip_records.append({
                "name": clip.name,
                "firstFrame": first_frame,
                "frameCount": FRAMES_PER_CLIP,
                "fps": clip.fps,
                "loop": clip.loop,
                "description": clip.description,
            })
            first_frame += FRAMES_PER_CLIP

        for clip in asset.clips:
            for frame_index in range(FRAMES_PER_CLIP):
                vertices = sample_unit(asset, clip.name, frame_index)
                if len(vertices) != vertex_count:
                    raise ValueError(
                        f"Topology changed in {asset.name}/{clip.name}/{frame_index}: "
                        f"{len(vertices)} != {vertex_count}"
                    )
                values = array("f")
                for vertex in vertices:
                    values.extend(vertex[:12])
                    for axis in range(3):
                        minimum[axis] = min(minimum[axis], vertex[axis])
                        maximum[axis] = max(maximum[axis], vertex[axis])
                    if vertex[7] > 0.5:
                        team_vertices += 1
                    if vertex[7] not in (0.0, 1.0):
                        raise ValueError(f"Invalid team mask {vertex[7]}")
                if sys.byteorder != "little":
                    values.byteswap()
                handle.write(values.tobytes())

    expected_size = 24 + clip_count * 44 + frame_count * vertex_count * 48
    actual_size = path.stat().st_size
    if actual_size != expected_size:
        raise ValueError(f"Bad {path.name} size: {actual_size} != {expected_size}")
    if team_vertices == 0:
        raise ValueError(f"No team-mask vertices baked for {asset.name}")

    obj_path = write_static_obj(asset, first_sample) if write_obj else None
    report = {
        "sourceBlend": BLEND_PATH.name,
        "staticOBJ": obj_path.name if obj_path else None,
        "runtimeMesh": path.name,
        "vertexCount": vertex_count,
        "triangleCount": vertex_count // 3,
        "frameCount": frame_count,
        "clipCount": clip_count,
        "unitmeshBytes": actual_size,
        "bounds": {
            "minimum": [round(value, 5) for value in minimum],
            "maximum": [round(value, 5) for value in maximum],
        },
        "clips": clip_records,
        "teamMaskMaterials": sorted(TEAM_MASK_MATERIALS),
    }
    return report


def create_lod_asset(asset: UnitAsset, suffix: str, ratio: float) -> UnitAsset:
    """Clone the rest mesh and simplify it before armature deformation.

    Modifier order is important: decimation must happen before the existing
    Armature modifier so every baked animation frame has identical topology.
    """
    lod_mesh = asset.mesh.copy()
    lod_mesh.data = asset.mesh.data.copy()
    lod_mesh.name = f"{asset.name}_{suffix}_mesh"
    asset.collection.objects.link(lod_mesh)
    decimate = lod_mesh.modifiers.new(name=f"LOD {suffix}", type="DECIMATE")
    decimate.decimate_type = "COLLAPSE"
    decimate.ratio = ratio
    decimate.use_collapse_triangulate = True
    lod_mesh.modifiers.move(len(lod_mesh.modifiers) - 1, 0)
    return UnitAsset(
        name=asset.name,
        collection=asset.collection,
        armature=asset.armature,
        mesh=lod_mesh,
        clips=asset.clips,
        pose_function=asset.pose_function,
        actions=asset.actions,
    )


def remove_lod_asset(asset: UnitAsset) -> None:
    mesh_data = asset.mesh.data
    bpy.data.objects.remove(asset.mesh, do_unlink=True)
    if mesh_data.users == 0:
        bpy.data.meshes.remove(mesh_data)


def write_unit_lods(asset: UnitAsset) -> list[dict[str, object]]:
    reports = []
    for suffix, ratio, purpose in LOD_LEVELS:
        lod_asset = create_lod_asset(asset, suffix, ratio)
        try:
            report = write_unitmesh(
                lod_asset,
                output_name=f"{asset.name}-{suffix}",
                write_obj=False,
            )
        finally:
            remove_lod_asset(lod_asset)
        report["level"] = suffix
        report["targetRatio"] = ratio
        report["purpose"] = purpose
        reports.append(report)
    return reports


def write_manifest() -> None:
    manifest = {
        "format": FORMAT_MAGIC.decode("ascii"),
        "version": FORMAT_VERSION,
        "endianness": "little",
        "framesPerClip": FRAMES_PER_CLIP,
        "coordinateSystem": "Y-up, forward +Z, right +X",
        "vertexLayout": [
            "position: Float32x4 (x, y, z, 1)",
            "normalAndTeamMask: Float32x4 (nx, ny, nz, teamMask)",
            "uv: Float32x4 (u, v, 0, 0)",
        ],
        "atlas": f"../../Textures/{ATLAS_PATH.name}",
        "normalAtlas": f"../../Textures/{NORMAL_PATH.name}",
        "ormAtlas": f"../../Textures/{ORM_PATH.name}",
        "atlasGrid": {
            "columns": 4,
            "rows": 4,
            "cells": ATLAS_CELLS,
            "teamMaskMaterials": sorted(TEAM_MASK_MATERIALS),
        },
        "lodPolicy": {
            "selectionMetric": "projected unit height in pixels",
            "lod0MinimumPixels": 110,
            "lod1MinimumPixels": 45,
            "hysteresisFraction": 0.12,
            "note": "Suggested defaults; keep LOD0 for previews and selected hero-scale units.",
        },
        "units": {name: asset.report for name, asset in UNIT_ASSETS.items()},
    }
    MANIFEST_PATH.write_text(json.dumps(manifest, indent=2) + "\n", encoding="utf-8")


def preview_material(name: str, color, emission=False) -> bpy.types.Material:
    material = bpy.data.materials.new(name)
    material.use_nodes = True
    shader = material.node_tree.nodes.get("Principled BSDF")
    shader.inputs["Base Color"].default_value = color
    shader.inputs["Roughness"].default_value = 0.86
    if emission:
        shader.inputs["Emission Color"].default_value = color
        shader.inputs["Emission Strength"].default_value = 1.6
    return material


def look_at(obj: bpy.types.Object, target) -> None:
    obj.rotation_euler = (Vector(target) - obj.location).to_track_quat("-Z", "Y").to_euler()


def preview_snapshot(asset: UnitAsset, clip: str, frame_index: int,
                     source_scene: bpy.types.Scene, target_scene: bpy.types.Scene,
                     name: str, location) -> bpy.types.Object:
    current_scene = bpy.context.window.scene
    bpy.context.window.scene = source_scene
    asset.armature.animation_data.action = asset.actions[clip]
    source_scene.frame_set(frame_index + 1)
    bpy.context.view_layer.update()
    depsgraph = bpy.context.evaluated_depsgraph_get()
    evaluated = asset.mesh.evaluated_get(depsgraph)
    mesh = bpy.data.meshes.new_from_object(
        evaluated, preserve_all_data_layers=True, depsgraph=depsgraph,
    )
    obj = bpy.data.objects.new(name, mesh)
    obj.location = location
    target_scene.collection.objects.link(obj)
    bpy.context.window.scene = current_scene
    return obj


def add_preview_label(scene: bpy.types.Scene, camera: bpy.types.Object, text: str,
                      location, material: bpy.types.Material) -> None:
    curve = bpy.data.curves.new(f"label_{text}", "FONT")
    curve.body = text.upper()
    curve.align_x = "CENTER"
    curve.align_y = "CENTER"
    curve.size = 0.23
    curve.extrude = 0.004
    curve.materials.append(material)
    label = bpy.data.objects.new(f"label_{text}", curve)
    label.location = location
    label.rotation_mode = "QUATERNION"
    label.rotation_quaternion = (camera.location - label.location).to_track_quat("Z", "Y")
    scene.collection.objects.link(label)


def render_preview(source_scene: bpy.types.Scene) -> None:
    preview = bpy.data.scenes.new("Diadochi Unit Contact Sheet")
    bpy.context.window.scene = preview
    preview.render.engine = "BLENDER_EEVEE"
    preview.render.resolution_x = 2160
    preview.render.resolution_y = 1120
    preview.render.resolution_percentage = 100
    preview.render.image_settings.file_format = "PNG"
    preview.render.filepath = str(PREVIEW_PATH)
    preview.render.film_transparent = False
    preview.world = bpy.data.worlds.new("unit_preview_world")
    preview.world.color = (0.010, 0.014, 0.021)
    preview.view_settings.look = "AgX - Medium High Contrast"

    camera_data = bpy.data.cameras.new("unit_preview_camera")
    camera = bpy.data.objects.new("unit_preview_camera", camera_data)
    preview.collection.objects.link(camera)
    camera.location = (0.0, -13.5, 8.4)
    camera_data.type = "ORTHO"
    camera_data.ortho_scale = 10.8
    look_at(camera, (0.0, 0.20, 0.86))
    preview.camera = camera

    ground_material = preview_material("unit_preview_ground", (0.027, 0.034, 0.043, 1.0))
    ground_mesh = bpy.data.meshes.new("unit_preview_ground_mesh")
    ground_mesh.from_pydata([(-8.5, -5.0, -0.025), (8.5, -5.0, -0.025),
                             (8.5, 5.0, -0.025), (-8.5, 5.0, -0.025)], [], [(0, 1, 2, 3)])
    ground_mesh.materials.append(ground_material)
    ground = bpy.data.objects.new("unit_preview_ground", ground_mesh)
    preview.collection.objects.link(ground)

    top_items = [
        ("worker", "idle", 0, (-3.75, 1.65, 0.0), "WORKER — IDLE"),
        ("falangita", "idle", 0, (-1.35, 1.65, 0.0), "FALANGITA — IDLE"),
        ("ossibeles", "idle", 0, (1.30, 1.65, 0.0), "OSSIBELES — IDLE"),
        ("hipparchos", "idle", 0, (3.90, 1.65, 0.0), "HIPPOS — IDLE"),
    ]
    worker_items = [
        ("build", 3), ("berries", 1), ("mine", 3),
        ("farm", 1), ("livestock", 3), ("woodcut", 3),
    ]
    label_material = preview_material("unit_preview_labels", (0.86, 0.70, 0.32, 1.0), True)
    for unit, clip, frame, location, label in top_items:
        preview_snapshot(UNIT_ASSETS[unit], clip, frame, source_scene, preview,
                         f"preview_{unit}_{clip}", location)
        add_preview_label(preview, camera, label,
                          (location[0], location[1] - 0.55, 0.03), label_material)
    for index, (clip, frame) in enumerate(worker_items):
        x = (index - 2.5) * 1.55
        location = (x, -1.48, 0.0)
        preview_snapshot(UNIT_ASSETS["worker"], clip, frame, source_scene, preview,
                         f"preview_worker_{clip}", location)
        add_preview_label(preview, camera, clip,
                          (x, -2.03, 0.03), label_material)

    sun_data = bpy.data.lights.new("unit_preview_sun", "SUN")
    sun_data.energy = 2.5
    sun_data.angle = 0.38
    sun = bpy.data.objects.new("unit_preview_sun", sun_data)
    sun.rotation_euler = (0.56, -0.42, -0.58)
    preview.collection.objects.link(sun)
    fill_data = bpy.data.lights.new("unit_preview_fill", "AREA")
    fill_data.energy = 1200.0
    fill_data.shape = "DISK"
    fill_data.size = 6.0
    fill = bpy.data.objects.new("unit_preview_fill", fill_data)
    fill.location = (-4.5, -5.0, 7.0)
    look_at(fill, (0.0, 0.0, 0.9))
    preview.collection.objects.link(fill)
    rim_data = bpy.data.lights.new("unit_preview_rim", "AREA")
    rim_data.energy = 900.0
    rim_data.size = 5.0
    rim = bpy.data.objects.new("unit_preview_rim", rim_data)
    rim.location = (5.0, 3.0, 5.5)
    look_at(rim, (0.0, 0.0, 1.0))
    preview.collection.objects.link(rim)

    bpy.ops.render.render(write_still=True)
    bpy.context.window.scene = source_scene


def print_report() -> None:
    print("UNIT_ASSET_REPORT_BEGIN")
    for name, asset in UNIT_ASSETS.items():
        report = asset.report
        bounds = report["bounds"]
        minimum, maximum = bounds["minimum"], bounds["maximum"]
        size = [maximum[index] - minimum[index] for index in range(3)]
        print(
            f"UNIT {name:10s} triangles={report['triangleCount']:5d} "
            f"vertices={report['vertexCount']:6d} frames={report['frameCount']:3d} "
            f"bounds={size[0]:.3f}x{size[1]:.3f}x{size[2]:.3f} "
            f"bytes={report['unitmeshBytes']}"
        )
        for lod in report["lods"]:
            print(
                f"  {lod['level'].upper():4s} triangles={lod['triangleCount']:5d} "
                f"vertices={lod['vertexCount']:6d} "
                f"ratio={lod['triangleCount'] / report['triangleCount']:.3f} "
                f"bytes={lod['unitmeshBytes']}"
            )
    print("UNIT_ASSET_REPORT_END")


def main() -> None:
    MODEL_DIR.mkdir(parents=True, exist_ok=True)
    TEXTURE_DIR.mkdir(parents=True, exist_ok=True)
    reset_blender()
    bpy.context.preferences.filepaths.save_version = 0
    source_scene = bpy.context.scene
    source_scene.name = "Diadochi Unit Assets"
    source_scene.frame_start = 1
    source_scene.frame_end = FRAMES_PER_CLIP
    source_scene.render.fps = 12

    derive_surface_maps(ATLAS_PATH)
    make_materials()
    build_worker()
    build_falangita()
    build_ossibeles()
    build_hipparchos()
    for asset in UNIT_ASSETS.values():
        create_actions(asset)

    write_mtl()
    for asset in UNIT_ASSETS.values():
        asset.report = write_unitmesh(asset)
        asset.report["lods"] = write_unit_lods(asset)
    write_manifest()

    for asset in UNIT_ASSETS.values():
        asset.armature.animation_data.action = asset.actions["idle"]
    bpy.context.scene.frame_set(1)
    bpy.ops.wm.save_as_mainfile(filepath=str(BLEND_PATH), compress=True)
    render_preview(source_scene)
    print_report()
    print(f"MASTER_BLEND {BLEND_PATH}")
    print(f"MANIFEST {MANIFEST_PATH}")
    print(f"PREVIEW {PREVIEW_PATH}")


if __name__ == "__main__":
    main()
