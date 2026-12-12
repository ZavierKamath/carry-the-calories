"""Copy cal's current recipe revisions into Carry once. Originals are read only."""

import argparse
import json
import subprocess
import urllib.request
import uuid


def output(*args):
    return subprocess.check_output(args, text=True).strip()


def api(path, body=None):
    token = output(
        "secret-tool", "lookup", "service", "carry-the-calories", "account", "phone"
    )
    request = urllib.request.Request(
        f"http://{output('tailscale', 'ip', '-4')}:3107/{path}",
        data=json.dumps(body).encode() if body else None,
        headers={
            "Authorization": f"Bearer {token}",
            "Content-Type": "application/json",
        },
    )
    with urllib.request.urlopen(request, timeout=15) as response:
        if body is None:
            return json.load(response)


def batches():
    for item in json.loads(output("cal-axi", "list", "--json"))["recipes"]:
        recipe = json.loads(output("cal-axi", "show", item["id"], "--full", "--json"))[
            "recipe"
        ]
        for ingredient in recipe["ingredients"]:
            for key in ("grams", "calories", "protein_g", "basis_g"):
                ingredient[key] = float(ingredient[key])
        yield {
            "id": str(
                uuid.uuid5(
                    uuid.NAMESPACE_URL,
                    f"urn:carry:cal:{item['id']}:{recipe['revision']}",
                )
            ),
            "name": recipe["name"],
            "variant": "From cal",
            "ingredients": recipe["ingredients"],
            "weight_g": float(recipe["weight_g"]) if recipe["weight_g"] else None,
        }


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--apply", action="store_true")
    apply = parser.parse_args().apply
    for batch in batches():
        if apply:
            api("commit", {"batch": batch, "rows": []})
            saved = next(b for b in api("recipes") if b["id"] == batch["id"])
            saved.pop("saved_at")
            if saved != batch:
                raise ValueError("Saved recipe differs from original")
        print("Verified" if apply else "Would copy", batch["name"])
