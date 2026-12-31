"""Pre-download real offline map tiles for the local iPad GCS HTML prototype.

Matches the folder convention in App/Map/TileCache.swift:
  prototype/tiles/esri_world_imagery/{z}/{x}/{y}.jpg
  prototype/tiles/esri_labels/{z}/{x}/{y}.png
  prototype/tiles/osm/{z}/{x}/{y}.png

Usage:
  python prototype/fetch_tiles.py
  python prototype/fetch_tiles.py --lat 37.9838 --lon 23.7275
"""
import argparse
import concurrent.futures
import math
import os
import urllib.request

HERE = os.path.dirname(os.path.abspath(__file__))
TILES_ROOT = os.path.join(HERE, "tiles")
USER_AGENT = "PossumPilot-Prototype/1.0 (local offline cache)"


def lat_lon_to_tile(lat: float, lon: float, z: int) -> tuple[int, int]:
    n = 1 << z
    lat_rad = math.radians(lat)
    x = int((lon + 180.0) / 360.0 * n)
    y = int((1.0 - math.asinh(math.tan(lat_rad)) / math.pi) / 2.0 * n)
    return max(0, min(n - 1, x)), max(0, min(n - 1, y))


def fetch_one(task: tuple[str, str, int]) -> tuple[bool, int]:
    url, dest, size_existing = task
    if size_existing > 1000:
        return True, size_existing
    os.makedirs(os.path.dirname(dest), exist_ok=True)
    req = urllib.request.Request(url, headers={"User-Agent": USER_AGENT})
    try:
        with urllib.request.urlopen(req, timeout=15) as resp:
            if resp.status != 200:
                return False, 0
            data = resp.read()
        if len(data) < 200:
            return False, 0
        with open(dest, "wb") as f:
            f.write(data)
        return True, len(data)
    except Exception:
        return False, 0


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--lat", type=float, default=37.9838)
    ap.add_argument("--lon", type=float, default=23.7275)
    args = ap.parse_args()

    providers = [
        ("esri_world_imagery", "jpg", [16, 17],
         "https://server.arcgisonline.com/ArcGIS/rest/services/World_Imagery/MapServer/tile/{z}/{y}/{x}"),
        ("esri_labels", "png", [16, 17],
         "https://services.arcgisonline.com/ArcGIS/rest/services/Reference/World_Boundaries_and_Places/MapServer/tile/{z}/{y}/{x}"),
        ("osm", "png", [16],
         "https://tile.openstreetmap.org/{z}/{x}/{y}.png"),
    ]

    tasks = []
    for folder, ext, zooms, tpl in providers:
        for z in zooms:
            cx, cy = lat_lon_to_tile(args.lat, args.lon, z)
            n = 1 << z
            for dx in range(-3, 4):
                for dy in range(-2, 3):
                    x, y = cx + dx, cy + dy
                    if 0 <= x < n and 0 <= y < n:
                        url = tpl.format(z=z, x=x, y=y)
                        dest = os.path.join(TILES_ROOT, folder, str(z), str(x), f"{y}.{ext}")
                        existing = os.path.getsize(dest) if os.path.exists(dest) else 0
                        tasks.append((url, dest, existing))

    print(f"Downloading {len(tasks)} tiles centered on ({args.lat}, {args.lon})...")
    ok = 0
    total_bytes = 0
    with concurrent.futures.ThreadPoolExecutor(max_workers=6) as pool:
        for success, size in pool.map(fetch_one, tasks):
            if success:
                ok += 1
                total_bytes += size

    print(f"Done: {ok}/{len(tasks)} tiles ready ({total_bytes / (1024 * 1024):.2f} MB) in {TILES_ROOT}")
    return 0 if ok == len(tasks) else 1


if __name__ == "__main__":
    raise SystemExit(main())
