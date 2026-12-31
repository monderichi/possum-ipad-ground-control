#!/usr/bin/env python3
"""Fixed no-fly zones around the fake drone (127.0.0.1:5798) for testing/sim/UITests/NFZUITests.swift.

  /inside.geojson   prohibited zone (300 m square) around home, a restricted zone to the east, a MOA around both
  /outside.geojson  one prohibited zone 6 km north, nothing at home
  /broken.geojson   HTTP 500
  POST /hazards     Overpass answer: a power line 10 m north of home (east-west), a school 300 m east
Property names follow the FAA special-use layer (NAME, TYPE_CODE), geometry is GeoJSON (lon, lat).
"""
import json
import math
from http.server import BaseHTTPRequestHandler, HTTPServer

LAT, LON = -35.3632621, 149.1652374  # fake_drone.py home


def square(name, code, north, east, half):
    dlat = 1 / 111320.0
    dlon = dlat / math.cos(math.radians(LAT))
    pts = [(-half, -half), (half, -half), (half, half), (-half, half), (-half, -half)]
    ring = [[LON + (east + x) * dlon, LAT + (north + y) * dlat] for x, y in pts]
    return {"type": "Feature", "properties": {"NAME": name, "TYPE_CODE": code},
            "geometry": {"type": "Polygon", "coordinates": [ring]}}


FILES = {
    "/inside.geojson": [square("TEST PROHIBITED", "P", 0, 0, 150), square("TEST RESTRICTED", "R", 0, 450, 120),
                        square("TEST MOA", "MOA", 0, 200, 900)],
    "/outside.geojson": [square("FAR PROHIBITED", "P", 6000, 0, 300)],
}


def hazards():
    def at(north, east):
        dlat = 1 / 111320.0
        return {"lat": LAT + north * dlat, "lon": LON + east * dlat / math.cos(math.radians(LAT))}
    school = [at(-50, 250), at(-50, 350), at(50, 350), at(50, 250), at(-50, 250)]
    return {"version": 0.6, "elements": [
        {"type": "way", "id": 1, "tags": {"power": "line", "voltage": "150000"}, "geometry": [at(10, -1500), at(10, 1500)]},
        {"type": "way", "id": 2, "tags": {"amenity": "school", "name": "TEST SCHOOL"}, "geometry": school}]}


class Handler(BaseHTTPRequestHandler):
    def do_POST(self):
        query = self.rfile.read(int(self.headers.get("Content-Length") or 0))
        ok = self.path == "/hazards" and b"power" in query
        body = json.dumps(hazards()).encode() if ok else b"{}"
        self.send_response(200 if ok else 500)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        zones = FILES.get(self.path.split("?")[0])
        body = json.dumps({"type": "FeatureCollection", "features": zones or []}).encode()
        self.send_response(200 if zones is not None else 500)
        self.send_header("Content-Type", "application/geo+json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, *args):
        pass


if __name__ == "__main__":
    HTTPServer.allow_reuse_address = True
    HTTPServer(("127.0.0.1", 5798), Handler).serve_forever()
