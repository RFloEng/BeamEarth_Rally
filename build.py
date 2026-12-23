"""python build.py            -> dist/earth_rally.zip (put it in BeamNG's mods folder)
python build.py --install  -> also copied to this computer's game, unpacked"""
import os
import shutil
import sys
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent
SRC = ROOT / "mod"
out = ROOT / "dist" / "earth_rally.zip"
out.parent.mkdir(exist_ok=True)
with zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED) as z:
    for f in sorted(SRC.rglob("*")):
        if f.is_file():
            z.write(f, f.relative_to(SRC).as_posix())
    z.write(ROOT / "LICENSE", "lua/ge/extensions/earthRally/LICENSE")
print(out)
if "--install" in sys.argv:
    user = Path(os.environ["LOCALAPPDATA"]) / "BeamNG" / "BeamNG.drive" / "current"
    if not user.is_dir():
        sys.exit(f"BeamNG's user folder is not there: {user}")
    dst = user / "mods" / "unpacked" / "earth_rally"
    if dst.exists():
        shutil.rmtree(dst)
    shutil.copytree(SRC, dst)
    print(dst)
