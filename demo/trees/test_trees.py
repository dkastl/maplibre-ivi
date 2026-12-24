# /// script
# requires-python = ">=3.10"
# dependencies = ["shapely>=2"]
# ///
"""Tests for trees.py: uv run demo/trees/test_trees.py

Copyright (c) 2026, the maplibre-ivi contributors. BSD-2-Clause.
"""

import json
import struct
import unittest

import trees
from shapely.geometry import Point

AREA = trees.Area("-0.13,51.50,-0.12,51.51")


def ring(west, south, east, north):
    return [{"lon": x, "lat": y} for x, y in (
        (west, south), (east, south), (east, north), (west, north), (west, south))]


def way(tags, *box):
    return {"type": "way", "id": 1, "tags": tags, "geometry": ring(*box)}


def relation(tags, outer, inner):
    return {"type": "relation", "id": 2, "tags": tags, "members": [
        # The outer ring in two pieces, as in real data.
        {"type": "way", "role": "outer", "geometry": outer[:3]},
        {"type": "way", "role": "outer", "geometry": outer[2:]},
        {"type": "way", "role": "inner", "geometry": inner}]}


class Trees(unittest.TestCase):
    wood = way({"natural": "wood"}, -0.129, 51.501, -0.121, 51.509)
    moat = relation({"natural": "water"}, ring(-0.127, 51.503, -0.123, 51.507),
                    ring(-0.126, 51.504, -0.124, 51.506))

    def test_no_trees_in_a_moat_but_on_its_island(self):
        water = trees.shape(self.moat, AREA)
        island = trees.shape(way({}, -0.126, 51.504, -0.124, 51.506), AREA)
        found = [Point(AREA.to(*t["geometry"]["coordinates"]))
                 for t in trees.trees({"elements": [self.wood, self.moat]}, AREA)]
        self.assertGreater(len(found), 1000)
        self.assertFalse([p for p in found if water.contains(p)])
        self.assertTrue([p for p in found if island.contains(p)])

    def test_same_trees_every_time(self):
        data = {"elements": [self.wood]}
        self.assertEqual(trees.trees(data, AREA), trees.trees(data, AREA))

    def test_a_relation_without_members_stops_the_build(self):
        with self.assertRaises(SystemExit):
            trees.shape({"type": "relation", "id": 3, "tags": {}}, AREA)

    def test_conifers(self):
        self.assertTrue(trees.conifer({"species": "Pinus thunbergii"}))
        self.assertTrue(trees.conifer({"leaf_type": "needleleaved"}))
        self.assertFalse(trees.conifer({"genus": "Prunus"}))
        self.assertFalse(trees.conifer({}))

    def test_models_are_one_metre_high_glb_files(self):
        for name, parts in trees.MODELS.items():
            data = trees.glb(parts)
            magic, version, size, length = struct.unpack("<4sIII", data[:16])
            self.assertEqual((magic, version, size), (b"glTF", 2, len(data)))
            gltf = json.loads(data[20:20 + length])
            tops = [gltf["accessors"][p["attributes"]["POSITION"]]["max"][1]
                    for p in gltf["meshes"][0]["primitives"]]
            self.assertAlmostEqual(max(tops), 1, places=2, msg=name)


if __name__ == "__main__":
    unittest.main()
