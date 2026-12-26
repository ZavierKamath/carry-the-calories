# Dictation replay

These are development fixtures, not a population accuracy estimate.
The Python experiment does not write to Postgres or change the Rust server.

From `backend/experiments`, run `python -B -m unittest` for offline draft tests.
For live scoring set `OPENROUTER_API_KEY` in the process environment and run `python bench.py replay.json` (billed).
The runner exits nonzero for any mismatch, including a missing variety or a provider error.
Use `--baseline --model google/gemini-3.1-flash-lite` for the original comparison prompt.
Each line in `results/` contains one response after validation, elapsed request seconds, and reported USD cost.
The scorer checks order, count, name, amount within 0.005 and unit, with two alias rules in `normalized`.
It does not score calories, protein or nutrition lookup.

## Main mic: history and live nutrition

`python -B voice_score.py` scores the saved `results/voice-*.jsonl` offline. `python -B -m unittest` includes replay ordering and scoring tests. To collect new data, run e.g. `python -B voice_replay.py live --run --keyring > /tmp/voice-live.jsonl` (billed). Groups: `live`, `repeat`, `heavy`, `ordinary`, `control`, `history`, `challenge`. The scorer reads those seven files under `results/`, not `/tmp`. The runner uses the checkout's `extract.txt`, `interpret.txt` and nutrition prompt from `src/ai.rs`. Capture baseline: `82077cd`. No app, database, personal entries or audio uploads.

- `live` and `repeat`: two runs of 12 synthetic recordings (six scripts, two voices) from `long_audio.json`. Sample the last available phrase every 1.5 s, skip unchanged prefixes and stop at the last phrase. Luna drafts, Terra checks every third revision. `current` returns food rows only, as in iPhone `Diary.preview()`. `inline` asks the same calls for kcal and protein too, deferring history to Finish. The runner collects calls serially within a clip and replays their measured durations as concurrent requests, including checks, reference drafts, stale replies and cutoff at Finish. `heavy` runs a full history-aware interpretation plus a separate nutrition call for ordinary foods on each of the 61 updates instead.
- `ordinary`: the 56 final transcripts in `final_pass.cases()`, including two no-food cases. `current` uses the production prompts, `gate` adds an escape to a second history-aware planner only when needed, `context` includes history in the first request. All three use the same eight-recipe catalog and separate final nutrition step for ordinary foods. `control` repeats `current` to check run-to-run variation. Food matching uses `score_streams.equivalent` after lowercasing and normalizing units. Combined rows and most plurals count as misses. Nutrition deltas compare raw summed model outputs, not verified labels.
- `history`: 24 written examples with one small synthetic diary, including four existing recipe controls. `challenge`: 20 more written cases for `gate` with different foods and IDs, collected after the first tests without tuning the prompts. Score exact action objects including target IDs, ignoring order. These are plan tests, not execution tests. The relevant records and groups are supplied, not retrieved. No recipe construction, web searches, undo implementation, database writes or answer generation are included. No provider call uses the expected answer as input.

Reported pairs are median and inclusive p90. Elapsed time sums serial API requests, excluding on-device transcription, app networking, retrieval and rendering. Each run uses four workers; some runs overlapped. Costs sum reported OpenRouter usage including late calls. The 300-session projections pair the 12 long clips' first live run with those same clips' final calls. They are not a bill forecast for a different diary size, speaking duration or recipe mix.

### Results for the saved runs

- Keep history out of live updates. With the existing preview and history on demand at Finish, estimated cost for 300 long ordinary clips went from $0.74 to $0.76. Sending history and running the full nutrition path at every tick instead cost $3.13 including Finish. Its median update took 3.30 s and 23/61 revisions were late or superseded.
- On ordinary finals the gate escalated 0/56. Median time was 3.31 s vs 3.47 s current and 3.46 s control. Strict matches were 44/56 vs 42/56 and 41/56. On 54 food clips the median absolute difference from current was zero for both totals, p90 3.7 kcal and 0.37 g protein. This is agreement, not accuracy. The history plan matched 24/24 and 20/20 on the two small fixtures. Current matched 6/24 on the first.
- Inline nutrition plus the gate projected to $0.83 per 300 long clips. Median response was 0.64 s across both live runs, with the first complete nonempty preview about 3.62 s after recording started. But 9/118 nonempty visible responses lacked complete nutrition. Across consecutive visible responses, 22/175 repeated food rows with identical names, amounts and units changed by at least 25 kcal or 3 g protein. One third cup flour appeared as 455 kcal. Do not use these provisional numbers for saves. Baseline live medians varied from 1.49 to 0.71 s, so this does not show a speedup.

## Photos while dictating

`python -B photo.py --score results/photo-*.jsonl` scores the saved runs offline. To collect more (billed), run `python -B photo.py final-low luna-none --keyring --images DIR > /tmp/photo.jsonl`. DIR holds the pictures named in `photo_cases.json`: ten-digit names are [Nutrition5k](https://github.com/google-research-datasets/Nutrition5k) overhead `rgb.png` files (CC BY 4.0), 13-digit names are Open Food Facts label photos (CC BY-SA). They aren't committed.

26 weighed cafeteria plates, 7 US labels and 2 two-photo meals, with written transcripts that state some weights and leave the rest to the photo. `[photo N]` marks the word being spoken at the shutter. `words` is the current pipeline with no photo. `final-*` attaches the photo to the Finish call. The others describe the photo at the shutter and send only those notes to Finish. One full run of all ten arms, then two more of five arms on plates and mixed meals. `src/photo_live.txt` was only used for the prototype videos and has no accuracy score.

- On the 21 plates the current pipeline could log from words alone, median calorie error went from 12.4% (one run) to 5.6% with `final-low` (three runs). Words alone could not log the other five.
- All 7 labels came out within 0.1% with the photo attached. Without it one failed and the rest had a 36% median error.
- `final-low` kept every spoken weight and wasn't slower: median 3.6 s after Finish vs 4.1 s for words on the same 21 meals. Upload time from a phone isn't included.
- The vision arms are within noise of each other. Reasoning on the shutter call took it from 1.0 s to 4.1 s on Luna with no clear gain.
- With no spoken weights and nothing else to go on (3 meals, 3 runs), `final-low` was high every time, by 18 to 57%. Don't present those as more than a guess.
- Cost was about $0.0012 per meal for Finish. The 630 saved results cost $1.18.

Cafeteria plates shot from a fixed overhead camera are easier than a dim restaurant. Repeat this on real phone photos before trusting the numbers.

## Audio sources

`cases.json` and `holdout.json` contain the original scripts and expected labels.
Piper generated the first 12 with en_US-lessac-medium and the next eight with en_US-ryan-medium.
`replay.json` includes the first voice and four human-read LibriVox excerpts, both intact and split every eight seconds.
`ryan.json` contains the second voice transcripts.
`partial.json` contains re-transcriptions of growing prefixes at two-second intervals, not a streaming Apple Speech session.
Human recipe labels are manual interpretations of the ingredient lists, not verified personal food diaries.

- [A Little Book for a Little Cook](https://archive.org/details/littlebookforalittlecook_1505_librivox), 04 Biscuits 20–39 s and 06 Sponge Cake 20–43 s.
- [Chocolate and Cocoa Recipes](https://archive.org/details/chocolaterecipes_1403_librivox), 02 Plain Chocolate 20–34 s, quantities for the full recipe.
- [Vegetarian Cook Book](https://archive.org/details/vegetariancookbook_1602_librivox), 03 Salad Dressings 15.6–25.2 s, ambiguous oil and unmeasured ingredients.

Use the original MP3, not the 128kb derivative.
Convert to PCM with `ffmpeg -i input.mp3 -ss 20 -t 19 -ac 1 -ar 16000 -f s16le clip.pcm`.
From `backend/`, place the Parakeet TDT v3 model under `models/parakeet-tdt-0.6b-v3/` and run `cargo run --example replay -- clip.pcm`.
Set `CHUNK_SECONDS=8` to reproduce the split condition.

## Interpretation

The four model-named files used the same baseline on cases, replay and partial.
`test1` through `test3` used Gemini 3.1 Flash Lite on Ryan, each scoring 6/8 before refinement.
`refined` includes all 50 evaluations after revising the prompt for ownership and size, so Ryan is no longer held out.
That fixed the extra eggs from a friend's meal but divided the chocolate recipe by six and still assigned one tablespoon to multiple ingredients in the dressing.
Verify ambiguous portions before saving.

Use a fresh `Draft` per recording and a strictly increasing revision for each changed transcript, including a separate final revision.
Only the common prefix of two consecutive drafts is stable during speech.
The final response replaces the draft for review, not automatic persistence.

## GPT-6 revision experiment

Run `python -B score_streams.py` to score the saved runs offline.
For a billed run on this laptop, use `python bench.py --keyring --model openai/gpt-6-luna --effort none spoken.json`.
The keyring lookup uses the desktop secret service, service `openrouter`, project `carry-the-calories`.
Do not print or commit the credential.

Each model received the refined prompt without Jev or any previous model output.
Luna and Terra ran with reasoning effort `none`, Luna also ran with `low`, and Sol required reasoning and ran with `low`.
The four `gpt-6*.jsonl` files combine `cases`, `replay`, `partial`, `ryan`, and `streams` in one 74-request run per configuration.
The `spoken-gpt-6*.jsonl` files contain 31 additional requests per configuration.
The Gemini control only reran `streams.json`.

`streams.json` contains six scripted sessions with three partials and a final each.
`spoken.json` uses those six final scripts spoken by Piper Lessac and Ryan, then transcribed by Parakeet at growing two-second prefixes and at the end.
The partial labels describe the intended food, even when a clipped word was mistranscribed, so partial errors include transcription errors.
The raw `ok` field always uses the original strict scorer.
For food diary scoring only, `score_streams.py` also ignores row order, normalizes oat/oats and reverses comma-separated modifiers.
It keeps duplicates, amounts, units, and food varieties.
The 32 final clips are the 12 original Piper clips, eight Ryan clips and 12 new clips, representing 26 distinct scripts.
This is a development set with repeated scripts, not independent samples of human dictation.
Median latency and cost include all 105 requests per configuration with four workers and concurrent runs, excluding audio processing.

The two-snapshot common prefix appeared in only three of Terra's 19 new partial snapshots.
One of those still showed bread during an unfinished cancellation.
Show the latest draft provisionally, and only accept a reviewed final transcript for logging.

## Hybrid replay

Run `python -B hybrid.py` for the offline comparison and `python -B -m unittest` for revision and timing tests.
`long_sessions.json` defines six scripts as successive phrases, additions, and optional zero-based indexes to remove from the previous expected list before adding rows.
Each phrase was synthesized separately with each of the two Piper voices, followed by 200 ms of silence.
`long_audio.json` records the elapsed seconds and Parakeet transcript of every cumulative clip.
The phrase boundaries are known in this test, unlike live Apple dictation.

OpenRouter returned 76 snapshots per model with reasoning disabled, plus 24 follow-up Luna calls with a prior Terra draft and its corresponding transcript.
`anchored_cases()` reconstructs those prompts.
One Luna serving failed validation, so that snapshot counts as a miss and its unreported cost and latency are excluded.
The simulator retains the previous draft on error.

The `final` policy uses Terra only on stop while `third` also substitutes Terra every third update.
`parallel` sends those intermediate checks alongside Luna, prioritizing Terra on the same revision and rejecting older replies.
`anchored` and `parallel-anchor` also feed the latest available Terra check into subsequent Luna calls.
All Terra finals use the full final transcript alone and share the same recorded response for a given session.

`live` counts matches after each revision's selected responses, even if superseded before display.
`correct_time_pct` instead replays measured API durations, counting the time the visible draft matches the current label from the first phrase boundary to stop.
This includes waiting for replies and excludes the time before the first phrase, transcription latency and network contention between concurrent calls in a real app.
Costs are per 12 sessions, not additive across policies that reuse responses.

## Final verification

`python -B final_pass.py` compares fresh GPT-6.1 Terra calls on the same 56 final transcripts, without Jev, draft predictions, or earlier transcript versions.
The 32 synthetic diary clips and 12 longer recordings are joined by 12 new scripts in `final_challenges.json`.
Those alternate Lessac and Ryan, starting with Lessac, and use the local Parakeet model on each whole recording.
`final_audio.json` contains their transcripts.
This is a test of entry extraction, not nutrition estimates, live iPhone transcription or human speech accuracy.

To repeat one billed run from this directory, export the inputs with `python -B final_pass.py --export > /tmp/ctc-final-cases.json` and run `python -B bench.py --keyring --model openai/gpt-6.1-terra --effort high /tmp/ctc-final-cases.json`.
Each effort has one full run, with two additional runs each for low and high to check repeatability.
The offline report uses the same order-insensitive scoring as the earlier stream comparison, not the stricter per-line `ok` field.
It counts a missing serving and an extra preparation adjective as mismatches, even when the quantity is right in the latter case.
The monthly cost estimate replaces only the final call in the previous parallel-anchor simulation and scales those 12 longer recordings to 300 sessions.
The reported API timings include concurrent benchmark load but no transcription or nutrition lookup.
