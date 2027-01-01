#!/usr/bin/env bash
set -euo pipefail

: "${GITHUB_WORKSPACE:?GITHUB_WORKSPACE is required}"
: "${AIO_PROJECT:?AIO_PROJECT is required}"
SOURCE_DIR="${GITHUB_WORKSPACE}/source"
DIST_DIR="${GITHUB_WORKSPACE}/dist"
mkdir -p "$DIST_DIR"
test -d "$SOURCE_DIR/.git" || { echo "Pinned upstream source is missing" >&2; exit 1; }

case "$AIO_PROJECT" in
  switchscript)
    cd "$SOURCE_DIR"
    bash ./switchScript.sh
    test -d SwitchSD
    zip -qr "$DIST_DIR/SwitchScript-SwitchSD.zip" SwitchSD
    ;;
  atmosphere-for-switch)
    cd "$SOURCE_DIR"
    for entry in \
      "switchScript.sh:SwitchSD:Full" \
      "switchScript_Pure.sh:AMS-Pure:Pure" \
      "switchScript_Tesla.sh:AMS-Tesla:Tesla" \
      "switchScript_Horizon-OC.sh:Horizon-OC:Horizon-OC"; do
      IFS=: read -r script output label <<< "$entry"
      echo "::group::Building gzk47 $label"
      sh "./.github/workflows/$script"
      test -d "$output" || { echo "Missing $output from $script" >&2; exit 1; }
      zip -qr "$DIST_DIR/Atmosphere-for-Switch-$label.zip" "$output"
      echo "::endgroup::"
    done
    ;;
  ascent)
    cd "$SOURCE_DIR"
    python -m pip install -r requirements.txt
    cd src
    # Upstream ovl-sysmodules v1.5.4 switched from a raw .ovl to an NX ZIP.
    # Adapt only the known legacy recipe; never substitute the alternate ounce package.
    python - <<'PYRECIPE'
import json
from pathlib import Path
p = Path("settings.json")
settings = json.loads(p.read_text(encoding="utf-8"))
module = settings["moduleList"]["ovlsysmodules"]
if module["repo"] != "ppkantorski/ovl-sysmodules":
    raise SystemExit("Unexpected ovl-sysmodules upstream; review the recipe")
zip_pattern = r"^ovlSysmodules-nx\.zip$"
old_pattern = r".*ovlSysmodules.*\.ovl"
old_steps = [
    {"name": "create_dir", "arguments": ["switch/.overlays"]},
    {"name": "move", "arguments": ["ovlSysmodules.ovl", "switch/.overlays/ovlSysmodules.ovl"]},
]
if module["regex"] == [old_pattern] and module["steps"] == old_steps:
    module["regex"].append(zip_pattern)
    module["steps"].insert(0, {"name": "extract", "arguments": [zip_pattern]})
    p.write_text(json.dumps(settings, indent=4, ensure_ascii=False) + "\n", encoding="utf-8")
    print("Applied ovl-sysmodules NX ZIP compatibility to the pinned build checkout only")
elif zip_pattern in module["regex"] and any(s.get("name") == "extract" for s in module["steps"]):
    print("Pinned upstream already supports the NX ZIP")
else:
    raise SystemExit("Unexpected ovl-sysmodules recipe; refusing an unreviewed build change")
PYRECIPE
    python ./start.py -gt="${GITHUB_TOKEN:-}"
    # Validate the actual overlay in each active package which requires the module.
    python - <<'PYVERIFY'
import json
from pathlib import Path
from zipfile import ZipFile
settings = json.loads(Path("settings.json").read_text(encoding="utf-8"))
version = json.loads(Path("version.json").read_text(encoding="utf-8"))["releaseVersion"]
for package in settings["packages"]:
    if package["active"] and "ovlsysmodules" in package["modules"]:
        asset = Path(f"ascent-{package['name']}_v{version}.zip")
        with ZipFile(asset) as z:
            entry = z.getinfo("switch/.overlays/ovlSysmodules.ovl")
            if entry.file_size <= 0:
                raise SystemExit(f"Empty ovl-sysmodules overlay in {asset}")
        print(f"Verified ovl-sysmodules in {asset}")
PYVERIFY
    printf '%s\n' 'Ascent compatibility: use official ovlSysmodules-nx.zip or legacy raw overlay; verify overlay in all required packages.' > "$DIST_DIR/ASCENT-COMPATIBILITY.txt"
    shopt -s nullglob
    files=( ./*.zip )
    test "${#files[@]}" -gt 0 || { echo "Ascent produced no ZIP" >&2; exit 1; }
    cp -v -- "${files[@]}" "$DIST_DIR/"
    ;;
  vanillatmosphere)
    cd "$SOURCE_DIR"
    python -m pip install -r requirement.txt
    python ./vanillatmosphere.py
    test -d artifact
    test -n "$(find artifact -type f -print -quit)"
    ( cd artifact && zip -qr "$DIST_DIR/Vanillatmosphere-artifact.zip" . )
    ;;
  *)
    echo "Unknown AIO_PROJECT=$AIO_PROJECT" >&2
    exit 2
    ;;
esac

shopt -s nullglob
archives=( "$DIST_DIR"/*.zip )
test "${#archives[@]}" -gt 0 || { echo "Build produced no ZIP archives" >&2; exit 1; }
for archive in "${archives[@]}"; do
  unzip -tqq "$archive"
done
(
  cd "$DIST_DIR"
  sha256sum -- *.zip > SHA256SUMS
)
echo "Built ${#archives[@]} archive(s) for $AIO_PROJECT"
