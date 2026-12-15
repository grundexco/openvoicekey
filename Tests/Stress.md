# Deterministic Mac logic stress suite

Run from a clean checkout. Pilot and negative tests do not contribute to the full count.

    bash Scripts/stress.sh negative
    bash Scripts/stress.sh pilot
    bash Scripts/stress.sh full
    OVK_RUN=second bash Scripts/stress.sh full
    bash Scripts/stress.sh replay delivery 2301

Set OVK_REPORT_ROOT to a private directory for receipts. The default is under .build. Resume with the same run name. The SHA-256 of the Swift inputs, runner, model manifest, Info.plist and version, Git HEAD, OS, architecture and Swift version identify compatible runs. Every batch validates candidate identity, seed, version, bounds, canonical input digest and completion counts. An incomplete batch runs again. A mismatched receipt is an error. A failed test prints the ordered actions, first isolated failing operation if available, and a replay command.

One case is one ordered sequence or language pipeline. Every fixed-width sequence is enumerated once. A stride of 257 is coprime to each alphabet size and fixed seed 5199435 changes ordering only. The runner reconstructs the canonical key and rejects repeated keys per group. Operations in different positions are order-sensitive. Internal steps, multiple checks, pilot, fault injection, repetition for reproducibility and resumed batches add zero to distinct coverage. Tests use deterministic timestamps, simulated writes, fake clipboard generations, public synthetic names and in-memory history. They do not use user input, AX, microphone, real clipboard, API calls or inference.

|Group|Distinct inputs|What the oracle checks|
|---|---:|---|
|Delivery|29⁴ = 707281|Four consecutive insertions into a simulated Unicode document. Route table and exact cumulative content cover native, web and persistent paste, refusal, secure or disabled field, invalid range, native and web replacement, selection resizing and collapse before fallback, process, window, element, offset and focus changes between attempts, clipboard races, fallback disabled and ambiguous errors.|
|Session|8⁶ = 262144|Six back-to-back takes with start or listening cancellation, decoding cancellation, double start or stop, stale start or completion and invalid early finish. Check state, token freshness and completion count.|
|Shortcut|12⁵ = 248832|Five gestures with left and right options, command, repeated edges, counter rollover, simultaneous modifiers, unknown flag, held-key repeat and release at or beyond 1.5 seconds. Compare every delivered key in order.|
|Retention|19⁴ = 130321|Four writes with a clock advanced to expiry boundaries, retention changes, current, invalid or superseded generation and clipboard type policy. Compare actual ordered survivors with a deadline-based reference list.|
|Language|16⁴ = 65536|Unicode and multiword replacements × punctuation contexts × cleanup or spelling and filler forms × two provider response formats with success, invalid JSON and six HTTP failures. Verify exact text and refused responses.|

The total is 1,414,114 synthetic cases. There is no inference of independent user trials. The order of steps can produce the same observable outcome for different input sequences. Native field access, focus timing, clipboard restoration, actual shortcuts and speech are separate checks.
