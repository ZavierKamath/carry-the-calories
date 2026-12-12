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
