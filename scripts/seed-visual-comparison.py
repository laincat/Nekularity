"""Seed an installed visual-test simulator. Usage: python3 scripts/seed-visual-comparison.py UDID [bundle-id]."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import subprocess
import time


FIXTURES = Path(__file__).resolve().parents[1] / "UITests/Fixtures/seed"
EMPTY = {"id": "visual-empty", "name": "空白环境", "created": 750000000}
POPULATED = {"id": "visual-collection", "name": "山海书房", "created": 750000000}


def save(path, value):
    temporary = path.with_suffix(".visual-tmp")
    temporary.write_text(json.dumps(value, ensure_ascii=False, indent=2), encoding="utf-8")
    temporary.replace(path)


def plugin(kind, key, name, filename):
    body = (FIXTURES / filename).read_text(encoding="utf-8")
    return dict(type=kind, key=key, name=name, version="1.0.0", body=body,
                sha256=hashlib.sha256(body.encode()).hexdigest(), origin="file",
                enabled=True, attribution={}, indexAttribution={})


def seed(support, single_book=False):
    manifest = support / "profiles.json"
    profiles = json.loads(manifest.read_text(encoding="utf-8")) if manifest.exists() else []
    for profile in (EMPTY, POPULATED):
        directory = support / "Profiles" / profile["id"]
        directory.mkdir(parents=True, exist_ok=True)
        if not any(entry["id"] == profile["id"] for entry in profiles):
            profiles.append(profile)
    full = support / "Profiles" / POPULATED["id"]
    save(full / "plugins.json", [plugin("comic", "visual_archive", "山海文库", "visual_comic.js"),
                                 plugin("video-js", "visual_cinema", "远景放映室", "visual_video.js")])
    origin = "http://127.0.0.1:18731/visual-cover-"
    comic = dict(source="visual_archive", id="1", title="潮汐来信", cover=origin + "1.jpg")
    # Mine opens on the current local day. A fixed epoch drops its timeline rows.
    timestamp = int(os.environ.get("VISUAL_HISTORY_EPOCH", time.time()))
    history = [dict(comic, chapter="海岸线", chapterID="1", chapterIndex=0,
                    page=3, percent=38, time=timestamp),
               dict(source="visual_cinema", id="ridge", title="山脊以北", cover=origin + "4.jpg",
                    chapter="第一集", chapterIndex=0, lineID="main", episodeID="first", kind="video",
                    seconds=12, duration=30, percent=40, time=timestamp - 60)]
    history[0].update(pageCount=8, unitCount=2, cover="http://127.0.0.1:18731/visual-coast.jpg")
    items = [comic] + [dict(source="visual_archive", id=str(i), title=title,
                            cover=f"{origin}{i}.jpg")
                       for i, title in enumerate(["星际列车", "朱雀街", "群山以北", "雪国车站", "落日航线", "山野有声", "月海潜行"], 2)]
    if single_book:
        items = [comic]
        history[0].pop("pageCount")
        history[0].pop("unitCount")
    save(full / "shelf.json", dict(history=history, folders=[dict(name="收藏", items=items)]))
    save(full / "searches.json", {"queries": ["山海", "旅行"]})
    save(manifest, profiles)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("udid")
    parser.add_argument("bundle", nargs="?", default="com.laincat.nekularity")
    parser.add_argument("--single-book", action="store_true", help="Restore the one-book legacy shelf fixture")
    args = parser.parse_args()
    container = subprocess.check_output(["xcrun", "simctl", "get_app_container", args.udid,
                                         args.bundle, "data"], text=True).strip()
    seed(Path(container) / "Library/Application Support/Nekularity", single_book=args.single_book)
