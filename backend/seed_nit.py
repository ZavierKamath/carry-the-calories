# /// script
# dependencies = ["psycopg[binary]>=3.2,<4"]
# ///
"""Import the signed-in local NIT user's logs. Dry run unless --apply is passed."""

import argparse
import json
import subprocess
import urllib.request
from datetime import date, datetime
from uuid import NAMESPACE_URL, uuid5

import psycopg


def source_rows():
    with urllib.request.urlopen("http://127.0.0.1:8765/logs", timeout=45) as response:
        logs = json.load(response)["logs"]
    if not logs or len({row["id"] for row in logs}) != len(logs):
        raise ValueError("Expected a nonempty diary with distinct NIT IDs")
    for row in logs:
        timestamp = datetime.fromisoformat(row["created_at"])
        if timestamp.tzinfo is None or not row["description"].strip():
            raise ValueError("Invalid NIT log")
        yield (
            uuid5(NAMESPACE_URL, f"urn:carry-the-calories:nit:logs:{row['id']}"),
            timestamp,
            date.fromisoformat(row["day"]),
            row["description"],
            row["calories"],
            row["protein"],
        )


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--apply", action="store_true")
    args = parser.parse_args()
    rows = list(source_rows())
    url = subprocess.check_output(
        [
            "secret-tool",
            "lookup",
            "service",
            "carry-the-calories",
            "account",
            "database",
        ],
        text=True,
    ).strip()
    with psycopg.connect(url, connect_timeout=10) as db:
        db.execute("SET LOCAL lock_timeout = '5s'")
        db.execute(
            "CREATE TEMP TABLE incoming (id uuid PRIMARY KEY, datetime timestamptz, diary_day date, name text, calories float8, protein float8) ON COMMIT DROP"
        )
        with db.cursor().copy("COPY incoming FROM STDIN") as copy:
            for row in rows:
                copy.write_row(row)
        db.execute("ALTER TABLE public.logs ADD COLUMN IF NOT EXISTS diary_day date")
        new = db.execute("""INSERT INTO public.logs (id, datetime, diary_day, name, calories, protein)
            SELECT * FROM incoming ON CONFLICT (id) DO NOTHING""").rowcount
        # Compare every field inside the same transaction before committing.
        mismatches = db.execute("""SELECT count(*) FROM incoming i LEFT JOIN public.logs d USING(id)
            WHERE (d.datetime,d.diary_day,d.name,d.calories,d.protein) IS DISTINCT FROM
                  (i.datetime,i.diary_day,i.name,i.calories,i.protein)""").fetchone()[0]
        if mismatches:
            raise ValueError(
                f"{mismatches} conflicting entries; rolling back, no overwrites"
            )
        totals = db.execute("""SELECT count(*), count(distinct d.diary_day), sum(d.calories), round(sum(d.protein)::numeric, 3)
            FROM public.logs d JOIN incoming USING(id)""").fetchone()
        if not args.apply:
            db.rollback()
    print("Committed" if args.apply else "Rolled back dry run", new, "new;", *totals)


if __name__ == "__main__":
    main()
