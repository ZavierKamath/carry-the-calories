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
    "StartFoodDictation",
}
for key in ("LogMeal", "DictateMeal", "MakeRecipe"):
    action = data["actions"][key]
    assert action["authenticationPolicy"] == 0 and action["isAuthPolExplicit"]
    assert action["supportedModes"] == 1 and not action["openAppWhenRun"]
    assert len(action["parameters"]) == 1 and not action["parameters"][0]["isOptional"]
start = data["actions"]["StartFoodDictation"]
assert start["authenticationPolicy"] == 2 and start["isAuthPolExplicit"]
assert start["supportedModes"] == 2 and start["openAppWhenRun"]
assert start["isDiscoverable"] and start["parameters"] == []
phrases = (meta / "root.ssu.yaml").read_text()
assert "Dictate food in ${+applicationName}" in phrases
assert "In ${+applicationName} log ${SpokenMeal}" in phrases
assert "Log food in ${+applicationName}" in phrases
assert "Save a recipe in ${+applicationName}" in phrases
assert (meta / "nlu/nlu.lzfse").stat().st_size > 0
print("Validated foreground dictation, background intents, lock policy, phrases and Siri assets")
