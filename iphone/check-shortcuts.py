"""Validate the actual bundle before installing it on the phone."""

import json
import plistlib
from pathlib import Path

app = Path("xtool/Carry.app")
meta = app / "Metadata.appintents"
info = plistlib.loads((app / "Info.plist").read_bytes())
assert info["CFBundleDisplayName"] == "Carry the Calories"
data = json.loads((meta / "extract.actionsdata").read_bytes())
assert {s["actionIdentifier"] for s in data["autoShortcuts"]} == {
    "LogMeal",
    "DictateMeal",
    "MakeRecipe",
}
for key in ("LogMeal", "DictateMeal", "MakeRecipe"):
    action = data["actions"][key]
    assert action["authenticationPolicy"] == 0 and action["isAuthPolExplicit"]
    assert action["supportedModes"] == 1 and not action["openAppWhenRun"]
    assert len(action["parameters"]) == 1 and not action["parameters"][0]["isOptional"]
phrases = (meta / "root.ssu.yaml").read_text()
assert "In ${+applicationName} log ${SpokenMeal}" in phrases
assert "Log food in ${+applicationName}" in phrases
assert "Save a recipe in ${+applicationName}" in phrases
assert (meta / "nlu/nlu.lzfse").stat().st_size > 0
print("Validated background intents, lock policy, phrases and Siri assets")
