# Carry the Calories

Home repo for "Carry the Calories"

See docs/ for more info

## App Concept

Carry the Calories is a voice-first SwiftUI food diary with a private Rust API.

## Linux desktop

Run `desktop/install.sh` to build the Rust and GPUI app and install it for your user. On Omarchy this also puts a fork and knife beside the clock. Click for today's calories and protein and the three latest logs, or right-click to open the notebook.
The bar keeps the last successful summary in memory until Carry's 4 a.m. day change.
Each opening runs `carry --summary` in the background and replaces the cached result only if it changed.
It does not keep GPUI, an audio recorder or a network connection running.

The notebook starts in dark mode.
Use the gear or Ctrl+, to switch to Light or System.
The last synced diary is cached in a user-only file at `~/.cache/carry/diary.json` so the notebook can open while it refreshes.

The launcher and widget use `carry --compact` to open a 460 × 620 floating window on Hyprland. This keeps the graphics buffers small on scaled displays without changing your window rules. Run `carry` in a terminal for normal tiling. When all active displays use NVIDIA on Wayland, the launcher selects NVIDIA Vulkan to avoid a blank window on hybrid laptops.
Otherwise it tries Vulkan first on NVIDIA systems and retries with GPUI's usual driver selection if opening the window fails.
Explicit driver overrides take precedence.

The desktop uses the iPhone build's `iphone.json`, Secret Service key and Tailscale API described below. It never needs database or AI credentials. Install Rust, the GPUI Linux build dependencies, `secret-tool`, FFmpeg with PulseAudio support and Superwhisper. The notebook syncs on open, focus and after saves. Click the refresh icon to sync by hand. Day boundaries follow the phone's 4 a.m. rule in the computer's local time zone.

- **Dictate** records up to three minutes. Finish sends the temporary WAV to your configured Superwhisper service, which may transcribe in the cloud and keep history. Carry sends the transcript to `/interpret`. Check the draft before saving. Escape cancels a recording without sending it.
- **Recipes** lets you dictate, type, or build a recipe by hand.
  Search by name or variation, edit ingredients and finished weight, look up a nutrition label, or make another batch.
  Saving a batch alone adds no food to the diary.
  Enter grams or a fraction like `1/4` to review a portion.
- **Ctrl+D** starts recording. **Ctrl+T** opens a description field without the mic. **Ctrl+N** adds food manually. **Ctrl+R** refreshes. Use Tab to move between fields, Enter to continue, Escape to go back and Ctrl+Q to close.

From `desktop/`, run `cargo test --release --locked` for the unit and API tests. Run `xvfb-run -a -s '-screen 0 1000x900x24' python tests/window.py` for the GPUI window test. It uses `xdotool`, an isolated HTTP fixture and fake audio tools. Set `CARRY_SHOTS` to an existing directory to capture each screen with ImageMagick.

## Change the diary by voice

Use **Say & snap** on iPhone, the **Dictate food** button shortcut, or Dictate or Ctrl+T on desktop. The iPhone previews food names while you speak.
Desktop transcribes the recording when you finish.
New food for the selected day opens the editable notebook, even if you name several foods, give calorie or protein labels, or repeat a past meal.
Select a number to edit it or use Follow up to correct the draft.
Add to note saves it and offers Undo for five seconds (Ctrl+Z on desktop).
Changes to existing records, mixed operations and other dates still get a separate review.

Try these in separate recordings:

- "Two 65 calorie rice cakes, a small pear and 15 calories worth of honey." Before saving, try "Actually the honey was 20 calories." Carry keeps the other draft rows, including manual edits.
- "Same breakfast as yesterday, but skip the banana and double the eggs."
- "Actually, that was closer to 200 grams."
- "Move my morning coffee to yesterday and delete the extra one from lunch."
- "Remember yesterday's lunch as my usual Chipotle order." Then "I had half my usual Chipotle order." You can also say "Forget my usual Chipotle order."
- "I gave away 100 grams of the buffalo chicken and finished the rest."
- "The batch actually weighed 820 grams." This leaves previous portions alone unless you request recalculation of linked portions.
- "How much protein would I have today if I added two eggs?" A projection doesn't log the eggs.
- "Undo my last save." This reverses one whole save, including manual changes, across devices. Check the listed dates and foods before confirming.

Review changes before saving. Reply to a question or correct the request by voice or text on iPhone and desktop. A history-based review, including an editable repeat of a past meal, expires after 15 minutes, a server restart, or another diary change. The server retains at most 32 pending reviews in memory per diary. Direct-save Siri actions and the dedicated recipe flow don't enable history edits.

New portions saved with a recipe link count against that batch. For older batches Carry doesn't assume the whole batch is still in the fridge. Tell it how many grams were left before you ate. Shared and discarded food reduce the balance without adding calories. A saved usual is a snapshot, not a recurring entry.

On history requests, the backend sends OpenRouter up to 96 candidate diary entries from the selected, current, previous and requested dates, recent matching names and the last save, along with usual names and items, batch summaries and the transcript. It uses local time and the 4 a.m. rollover. The server resolves the returned actions, calculates totals and saves the approved changes in one transaction. Startup creates an RLS-enabled `carry_voice` table for the single private diary's recipe links, balances, usuals, revision and one undo. No separate migration command is needed.

From `backend/`, run `cargo test --release --locked --bin api` for offline voice tests. `cargo test --release --locked --test voice -- --ignored` needs `CTC_BIND`, `CTC_TOKEN` and a fresh isolated `/demo` session. It makes billed model calls and checks review, save, retries, stale changes, queries and undo. See `backend/experiments/README.md` for the earlier performance experiments.

## Photos while dictating

**Say & snap** and **Dictate food** open the camera with the microphone on iPhone. Keep talking and tap the picture, press a volume button or press Camera Control to take a photo. A meal can have up to eight. Try these:

- "I had this plate *(photo)* with 210 grams of chicken and all the veggies, but only half of the potatoes."
- "Two of these *(photo of the nutrition label)*."
- Take a photo, say nothing and tap Finish.

To use a photo you already have, tap the pictures button beside the shutter and choose one or more. Dictation carries on while you choose, and the photos go with the words you were saying when you tapped. This uses the iPhone's own picker, so Carry only receives the photos you choose and needs no access to your library. Carry shrinks them like its own photos and drops their location before sending. Without camera permission, the button is in the dictation panel.

What you say wins over what the photo shows. Amounts judged from a photo have a `~`, which goes away once you correct the weight. Photo-only meals tend to read high, so say or weigh what matters. "Ignore that photo" leaves one out. Recipes and follow-ups are voice only.

Carry keeps the photos of meals you save. The first row of the meal shows a small print, and tapping the row opens it larger. Photos from a cancelled dictation or a deleted meal are removed after a day.

Each photo is a preview frame at up to 1024 pixels, so there is no shutter sound. The phone uploads it while you talk. Luna lists the foods for the live rows, and the Terra pass after Finish reads the photos with the transcript, where `[photo 1]` marks the word you were on. Startup creates the RLS-enabled `carry_photos` table. Diagnostics record photo sizes and AI replies, not the pictures. See `backend/experiments/README.md` for the measurements behind this.

From `backend/`, `cargo test --release --locked --test photo -- --ignored` needs `CTC_BIND`, `CTC_TOKEN` and `CTC_PHOTO`, a JPEG of a plate with vegetables. To check the flow on a phone without the camera or mic, copy `photo.jpg` and `photo.m4a` into the app's Documents and launch it with `--showcase --photos`. After changing how sound or pictures are captured, launch it with `--showcase --live` and play speech near the phone: that uses the real mic and camera, which the sample files skip. Add `--library` to `--photos` to add the photo as if you chose it, or to `--live` to open the photo library while dictating.

## Personal build on Linux

- Keep Tailscale connected on the iPhone and development machine.
- Install the Swift toolchain, xtool and the iOS 27.1 SDK using [omarchy-apple-dev](https://github.com/joshuaswarren/omarchy-apple-dev) in `~/Code/omarchy-apple-dev`.
- Store the server’s Tailscale IPv4 address and your Apple team ID in `~/.local/state/carry-gcp/iphone.json` as `{"host":"100.64.0.1","team":"EXAMPLE123"}` (replace both examples).
- The build reads the 64-character API token from Secret Service under `service carry-the-calories account phone`.
- For the laptop fallback, run `cd backend && CARGO_PROFILE_DEV_DEBUG=0 cargo build --bin api && systemctl --user restart carry-calories` after server edits.
- Run `iphone/build.sh run` from the project root with the iPhone plugged in to install or renew the free seven-day signature.
  If provisioning fails with `X-Apple-I-MD-M not found`, extract the official [xtool 1.26.0 AppImage](https://github.com/xtool-org/xtool/releases/tag/1.26.0) into `~/.local/lib/xtool-1.26.0`. The script signs with it when present and still builds with the pinned xtool. That version identifies the computer to Apple through `ani.sidestore.io`.
- `systemctl --user status carry-calories` checks the fallback server, which starts with the desktop session.
- To record the installed app, unlock the iPhone and run `iphone/record.sh` from the project root.
  To record only the screens where Gram moves, launch the app with `--showcase --gram`, then run `iphone/record.sh --export`.
  The showcase uses a synthetic breakfast recording, Apple on-device transcription, the configured API and a session-local Postgres table isolated from the personal diary.
  The script pulls the video over USB, adds the sample audio and relaunches the normal diary.

## Onboarding and diagnostics

The opening scene plays once, and the gear next to Gram opens Settings → Replay the introduction.
Settings → Appearance defaults to System, so Carry follows your iPhone's light or dark mode. Choose Light or Dark to keep that appearance in Carry, even when the phone switches. The choice stays on this iPhone.
Gram blinks, breathes and looks at what you touch. He makes his full entrance on the first look each day and after three hours away, and glances up otherwise. After 20 quiet seconds he fidgets once, after 60 he rests and stops redrawing, and from 10 p.m. to 4 a.m. he dozes off until you touch the screen. With Reduce Motion on, only his wink remains.
`GramRig.swift` holds the movement, `GramMotion.swift` runs it with the display, and `Gram.swift` draws his parts. The desktop still uses `Gram.png`.
Settings also controls the draft refresh interval, private diagnostics, audio, connection checks, and log deletion.
The latest 80 local activity lines include operation names, short session identifiers, response codes and timings, without meal text or audio.

Run `backend/debug.sql` as the Supabase database owner when deploying to a new project.
It creates a private schema with no grants to anon or authenticated, enables row-level security, and schedules hourly deletion of diagnostics older than 14 days.
The backend queues writes separately from saves, rotates at 64 MiB of diagnostic payloads and skips new diagnostic writes above 350 MiB of database usage.
Diagnostic data is best effort, not a backup.
View `carry_debug.events` from a privileged SQL session and group by `session_id`.
With diagnostics enabled, it records live and final transcripts, AI outputs and usage, saves, recipe edits and request timing.
It does not copy the diary on every refresh or record request headers.
With audio enabled, finished in-app dictations also attach up to 3 minutes of compressed AAC in the `audio` column.
Cancelled dictations can have partial transcript events but do not upload recordings.
Siri supplies text only.
The phone's Clear diagnostic logs action deletes the debug table contents and local activity, not saved meals or recipes.

## Google Cloud host

`carry-api` is a Debian 13 e2-micro in `us-central1-a` with a 10 GB standard persistent disk and no VM service account or public IPv4 address.
It connects directly to Supabase over IPv6 with certificate and hostname verification, not through the IPv4 pooler.
The build adds the configured IP as the only HTTP exception in the generated app.
To return to the laptop, change `host` in the local JSON to the laptop's `tailscale ip -4` and reinstall.

To administer the VM over Tailscale:

```sh
ssh -i ~/.local/state/carry-gcp/carry_key -o HostKeyAlias=carry-api \
  -o UserKnownHostsFile=~/.local/state/carry-gcp/known_hosts "carryadmin@$(jq -r .host ~/.local/state/carry-gcp/iphone.json)"
```

For a backend update, build with `cd backend && cargo build --release --locked --bin api` on the development machine.
Transfer `target/release/api` over SSH, install it as `/usr/local/bin/carry-api` and restart `carry-api.service`.
The VM uses a root-only `/etc/carry/api.env` and a public CA certificate at `/usr/local/share/carry-ca.crt`.
The host units and traffic rule live under `ops/gcp/`.
The service binds only to the VM's Tailscale address.

The project has a $10 monthly net budget with alerts at $0.10, $1, $5, $8 and $10.
Budget messages go through Pub/Sub and Eventarc to the `carry-cost-stop` workflow.
It can stop only this VM, and requests a stop once reported costs reach $5.
This is not a hard billing cap: reports can lag and stopping a VM does not delete its disk or stop other project charges.
The template in `ops/gcp/stop.yaml` takes the budget UUID as the workflow's `BUDGET_ID` environment variable.
The VM separately blocks public IPv6 egress after 4 billion bytes, resetting on boot and on the first of the month Pacific time.
That safety threshold is above the 1 GB free outbound allowance.
Google IAP SSH over private IPv4 remains available for recovery.

## Oracle capacity

`ops/carry-capacity.timer` runs every 15 minutes while the laptop user service is running.
The restricted launcher checks Chicago's free allowance and tries one Ubuntu A1 VM (1 OCPU, 2 GB RAM, 50 GB boot volume) in the dedicated Carry compartment.
It stops on success, an existing instance, a changed subscription or an authorization problem.
A launch does not automatically move the backend or change the phone.
Check `systemctl --user list-timers carry-capacity.timer` and `journalctl --user -u carry-capacity.service`.
Use `systemctl --user disable --now carry-capacity.timer` to stop attempts.
Machine-specific settings, SSH keys and the Python environment are under `~/.local/state/carry-oci`; the scoped Oracle API credential is in the desktop keyring.

## Recipes

Tap Recipes next to Add manually, long-press the mic for the recipe book, or use the normal microphone and say what you made.
For example: “Save my buffalo chicken recipe: 600 grams of cooked chicken breast, 120 grams of light cream cheese, and 80 grams of buffalo sauce.”
Next time, say “I made that buffalo chicken again with full-fat cream cheese instead.”
Each batch is separate, and the latest matching batch is the default for “I had 275 of that new buffalo chicken.”
You can leave minor seasonings unmeasured. Carry estimates them and can ask a follow-up question about a missing main ingredient quantity. Weights without units are grams for saved recipes.
A fraction such as 1/4 means a quarter of the entire batch.
Enter the finished batch weight if you weighed it, otherwise Carry sums ingredient weights.
Only eaten portions go in the diary, and the app computes them from ingredient labels rather than asking AI to guess the dish's nutrition.

Open a recipe and tap Edit to correct that batch in place, including the finished weight and ingredient labels.
Edits preserve the batch's creation date and leave previously logged portions alone.
Make a new batch instead if this week's version is different.
Each ingredient shows its nutrition per 100 g even when the original label uses a different serving size.
Check estimates online in the editor looks for sources without saving changes until you tap Save.

`python backend/seed_cal.py` previews the laptop's `cal-axi` recipes.
`--apply` copies their current revisions, including nutrition bases and sources, without modifying cal.
This is a one-time copy, not a sync.

`backend/tests/recipes/main.rs` exercises a remake, preserving the original, selecting portions from different versions and creating a batch while logging a portion.
Run it with `cargo test --test recipes -- --ignored` from `backend` with `CTC_BIND` and `CTC_TOKEN` set for the running service.
It uses the isolated `/demo` tables and makes live OpenRouter calls.
The Swift checks in `iphone/Tests` run on Linux using the commands at the top of each file.

## Start dictation with a button

**Dictate food** opens Carry on today's page and starts the microphone. Finish and review the meal before saving. Open Carry once to finish the introduction and grant microphone access. If you're already editing or reviewing a meal, the shortcut leaves it alone.

For the lower-right Camera Control, iOS only offers camera apps. If you don't otherwise use Magnifier, you can use it as the trigger:

1. In Settings → Camera → Camera Control, select Magnifier and Single Click.
2. In Shortcuts → Automation → + → App, choose Magnifier, Is Opened, and Run Immediately.
3. Tap Next, choose Carry the Calories → Dictate food as the action, and save. Test with the phone unlocked.

Magnifier appears briefly. Opening it any other way also triggers dictation. Disable the automation to use Magnifier normally again. For a direct shortcut instead, choose Settings → Action Button → Shortcut → Dictate food, then hold the upper-left button.

## Siri

Try “Hey Siri, in Carry the Calories log two eggs and a banana.”
If Siri doesn't match the inline meal, say “Hey Siri, log food in Carry the Calories” and answer the prompt.
To create a batch or describe a variation, try “Hey Siri, save a recipe in Carry the Calories.”
Long-press the microphone and choose Siri & Shortcuts to find the actions in Shortcuts.
These actions use the same interpretation as in-app dictation but save directly, without a review step.
They run in the background and allow locked invocation, subject to iOS Siri settings.
The phone must be powered on, with Siri available while locked and Tailscale connected.

Use `iphone/build.sh run` rather than plain `xtool dev run` so the package includes the generated App Intents metadata and English shortcut training files.
The build uses the Xcode 27.1 SiriSSUKitModel resources under `~/.cache/xtool/` and the signed bundle identifier for this Apple team.

## NIT history

`uv run backend/seed_nit.py` checks the local NIT service on port 8765 and rehearses the import inside a rolled-back transaction.
`--apply` commits the one-time import, including a nullable `diary_day` column so NIT's 4 a.m. Eastern rollover survives alongside each original timestamp.
Stable UUIDs prevent duplicate inserts; conflicting edits abort the transaction.
Running it again can restore previously deleted imported entries, so it is not a sync job.
New days start at 4 a.m. in the phone's local time zone, with the diary date stored separately from the timestamp.
The Past chart excludes today and fills missing or sub-1,000 kcal days since tracking began from the seven nearest complete days, with 20% added to calories only.
Switch between Calories and Protein, or select a day on the chart to open its note.
Hollow dots mark estimates. The list below always shows actual logs.

## Connection

Each API binds only to its Tailscale address on port 3107.
HTTP travels inside the encrypted tailnet, with an additional per-device bearer token.
The desktop keyring holds the database URL, OpenRouter key and device token.
`iphone/build.sh` embeds only the device token and the configured server address alongside local assets in an ignored file.
Do not share the signed app or its generated `Local.swift`.

The iPhone transcribes English locally and sends text, and any photos you take or choose while dictating, to the server for extraction via OpenRouter.
The photos of saved meals stay in the private Supabase database.
Optional audio diagnostics go to private Supabase storage through the server, never to the AI provider.
Luna revises provisional entries, Terra checks every third update, and a final Terra low-reasoning pass matches the transcript against recipe names, variations and dates.
For a new batch, Terra uses medium reasoning to describe changes to the selected ingredients; untouched ingredients retain their saved values.
For newly added or replaced ingredients, the backend asks Terra to check US nutrition labels with OpenRouter's Exa web search tool.
Each lookup uses the ingredient name, not the whole transcript, and is billed to the OpenRouter account.
It checks up to ten ingredients by weight, skipping user-provided labels and unchanged ingredients.
Carry only attaches links returned by search with the serving weight, calorie and protein values in the excerpt.
This does not guarantee the product or preparation is an exact match.
Unmatched estimates remain editable and marked Estimated.
Ordinary foods get a separate nutrition estimate only when calories or protein are missing. Supplied totals take precedence. Per-item labels are multiplied by the quantity. An iPhone follow-up on an unsaved meal sends the current draft and reply to the interpreter instead of estimating the whole meal again.
Review estimates before saving, especially for unspecified serving sizes.
The app caches the last synced diary for offline viewing; saves require the backend.
