#!/usr/bin/env python3
"""Prepare a regional OSM PBF for build-public-route-catalog.mjs."""

import argparse
import json
from pathlib import Path

import osmium


class TrailRelations(osmium.SimpleHandler):
    def __init__(self):
        super().__init__()
        self.elements = []
        self.way_ids = set()
        self.node_ids = set()

    def relation(self, relation):
        tags = dict(relation.tags)
        if tags.get("type") != "route" or tags.get("route") not in {"foot", "walking", "hiking"}:
            return
        if not (tags.get("name") or tags.get("ref")):
            return
        members = []
        for member in relation.members:
            members.append({"type": {"n": "node", "w": "way", "r": "relation"}[member.type],
                            "ref": member.ref, "role": member.role})
            if member.type == "w":
                self.way_ids.add(member.ref)
            if member.type == "n":
                self.node_ids.add(member.ref)
        self.elements.append({"type": "relation", "id": relation.id, "tags": tags, "members": members})


class TrailWays(osmium.SimpleHandler):
    def __init__(self, catalog):
        super().__init__()
        self.catalog = catalog

    def way(self, way):
        if way.id in self.catalog.way_ids:
            nodes = [node.ref for node in way.nodes]
            self.catalog.node_ids.update(nodes)
            self.catalog.elements.append({"type": "way", "id": way.id, "tags": dict(way.tags), "nodes": nodes})


class TrailNodes(osmium.SimpleHandler):
    def __init__(self, catalog):
        super().__init__()
        self.catalog = catalog

    def node(self, node):
        if node.id in self.catalog.node_ids and node.location.valid():
            self.catalog.elements.append({"type": "node", "id": node.id, "tags": dict(node.tags),
                                          "lat": node.location.lat, "lon": node.location.lon})


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("input", type=Path)
    parser.add_argument("output", type=Path)
    parser.add_argument("--bounds", required=True, help="Verified coverage box west,south,east,north")
    parser.add_argument("--version", required=True, help="Dataset name and date")
    args = parser.parse_args()
    try:
        west, south, east, north = map(float, args.bounds.split(","))
    except ValueError:
        parser.error("Expected a valid west,south,east,north coverage box")
    if not (-180 <= west < east <= 180 and -90 <= south < north <= 90):
        parser.error("Expected a valid west,south,east,north coverage box")

    # Separate passes keep only route relations and their actual member geometry.
    catalog = TrailRelations()
    catalog.apply_file(args.input)
    TrailWays(catalog).apply_file(args.input)
    TrailNodes(catalog).apply_file(args.input)
    with args.output.open("x", encoding="utf-8") as output:
        json.dump({"schemaVersion": 1, "dataVersion": args.version, "bounds": [west, south, east, north],
                   "elements": catalog.elements}, output, separators=(",", ":"))


if __name__ == "__main__":
    main()
