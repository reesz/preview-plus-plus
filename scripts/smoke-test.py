#!/usr/bin/env python3
"""Three small loader checks; generated 3MF packages are removed on exit."""
import json
import math
from pathlib import Path
import subprocess
import sys
import tempfile
from zipfile import ZIP_DEFLATED, ZipFile

ROOT = Path(__file__).resolve().parent.parent
HOST = Path(sys.argv[1]) if len(sys.argv) > 1 else ROOT / "build/macos-ext-previews.app/Contents/MacOS/MacPreviews"
CORE = "http://schemas.microsoft.com/3dmanufacturing/core/2015/02"
PRODUCTION = "http://schemas.microsoft.com/3dmanufacturing/production/2015/06"


def model(resources, build="", unit="millimeter"):
    return f'''<?xml version="1.0" encoding="UTF-8"?>
<model xmlns="{CORE}" xmlns:p="{PRODUCTION}" unit="{unit}">
<resources>{resources}</resources><build>{build}</build></model>'''


def mesh(vertices, last_index=2):
    points = "".join(f'<vertex x="{x}" y="{y}" z="{z}"/>' for x, y, z in vertices)
    return f'''<object id="1" type="model" pid="5" pindex="0"><mesh>
<vertices>{points}</vertices><triangles><triangle v1="0" v2="1" v3="{last_index}"/>
</triangles></mesh></object>'''


COLOR = '<basematerials id="5"><base name="Blue" displaycolor="#5599DD"/></basematerials>'


def package(path, main_model, extra=None):
    with ZipFile(path, "w", ZIP_DEFLATED) as archive:
        archive.writestr("[Content_Types].xml", '''<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">
<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>
<Default Extension="model" ContentType="application/vnd.ms-package.3dmanufacturing-3dmodel+xml"/></Types>''')
        archive.writestr("_rels/.rels", '''<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
<Relationship Id="model" Target="/3D/3dmodel.model" Type="http://schemas.microsoft.com/3dmanufacturing/2013/01/3dmodel"/></Relationships>''')
        archive.writestr("3D/3dmodel.model", main_model)
        for name, contents in (extra or {}).items():
            archive.writestr(name, contents)


def inspect(path):
    return subprocess.run([str(HOST), "--inspect", str(path)], capture_output=True, text=True, timeout=30)


def check(path, objects, triangles, dimensions):
    result = inspect(path)
    assert result.returncode == 0, result.stderr
    report = json.loads(result.stdout)
    assert report["objects"] == objects, report
    assert report["triangles"] == triangles, report
    assert len(report["dimensionsMM"]) == 3, report
    assert all(math.isclose(actual, expected, rel_tol=1e-5, abs_tol=1e-4)
               for actual, expected in zip(report["dimensionsMM"], dimensions)), report


def main():
    if not HOST.is_file():
        raise SystemExit("Build the app first with scripts/build.sh, or pass the host executable path.")
    with tempfile.TemporaryDirectory(prefix="3mf-smoke-") as temporary:
        folder = Path(temporary)
        colored = folder / "colored-components.3mf"
        components = '''<object id="2" type="model"><components>
<component objectid="1" transform="1 0 0 0 1 0 0 0 1 5 7 11"/>
<component objectid="1" transform="1 0 0 0 1 0 0 0 1 15 7 11"/>
</components></object>'''
        build = '''<item objectid="2" transform="1 0 0 0 1 0 0 0 1 100 200 300"/>
<item objectid="2" transform="1 0 0 0 1 0 0 0 1 120 200 300"/>'''
        package(colored, model(COLOR + mesh([(0, 0, 0), (2, 0, 0), (0, 3, 4)]) + components, build))
        check(colored, objects=2, triangles=4, dimensions=(32, 3, 4))
        print("PASS: colored mesh, translated repeated components and build instances")

        external = folder / "external-inches.3mf"
        components = '''<object id="2" type="model"><components>
<component objectid="1" p:path="/3D/Parts/inch.model" transform="1 0 0 0 1 0 0 0 1 10 0 0"/>
<component objectid="1" p:path="/3D/Parts/inch.model" transform="1 0 0 0 1 0 0 0 1 60 0 0"/>
</components></object>'''
        child = model(COLOR + mesh([(0, 0, 0), (1, 0, 0), (0, 2, 1)]), unit="inch")
        package(external, model(components, '<item objectid="2"/>'), {"3D/Parts/inch.model": child})
        check(external, objects=1, triangles=2, dimensions=(75.4, 50.8, 25.4))
        print("PASS: external production component converts inches and keeps parent offsets in mm")

        invalid = folder / "invalid-index.3mf"
        package(invalid, model(COLOR + mesh([(0, 0, 0), (1, 0, 0), (0, 1, 0)], last_index=9),
                               '<item objectid="1"/>'))
        result = inspect(invalid)
        assert result.returncode != 0, "Invalid triangle unexpectedly succeeded"
        assert "invalid triangle" in result.stderr.lower(), result.stderr
        print("PASS: invalid triangle index returns a clear error and nonzero status")


if __name__ == "__main__":
    main()
