# Audio refinement candidate 1.0.2

## Local checks before any build

Base commit 299ba0975833bbea0e7520b760f73bcb88904ba1 on continuous-reading. Keep this branch and the original source archive unchanged. Use a separate local branch for the patch. Leave remote workflows untouched.

From the patched project root, run the following in Terminal as your normal user.

    git diff --cached --check
    /bin/bash Validation/preflight.sh

The checks use temporary files, Python 3, a C11 compiler, Bash and standard command-line utilities. The installer fixtures substitute a temporary Applications directory and simulated macOS services. On Apple Silicon the script also uses Command Line Tools to run Swift reading tests and an exact comparison of the duration mapping against the expanded-index definition and type-check the host and provider against the Mac SDK without MLX. The Xcode-only SwiftUI preview is excluded. The MLX-dependent source and XCTest files receive syntax checks only. Stop on any failure. This script makes no network requests, installs nothing and starts no CI job.

Check that the prepared 36-second burst and concurrent offline tests both report zero shortage padding. In the deliberately starved non-offline test the reader requests arbitrary blocks faster than the producer can supply them. Padding is expected and varies by run. Every speech frame must survive in order. Test-only builds shorten the stall guard for the interrupted-producer case. The token checks verify source limits and retry behaviour. Actual phonemisation and inference require the complete Mac build.

To undo an applied and still staged patch on the isolated branch, first check for unrelated changes, then use git apply --reverse --check --index with the same patch path. Only if that succeeds and you want to undo the patch, repeat with --check removed. No hard reset is needed.

## Design and limits

The provider owns one 24 kHz mono Float32 ring per audio unit. A serial model actor generates bounded phrases. The first and subsequent text windows have ceilings of 150 and 300 graphemes. The opening targets 100 characters and prefers punctuation where possible. The engine applies 180 and 384 token budgets after phonemisation, within the hard limit of 510. Oversize parts split recursively in source order. Explicit pauses remain separate. Old tasks cannot publish into new generations. A running inference may finish before it observes cancellation. The retired Shared/StreamingAudioBuffer implementation is outside the provider path.

The ring holds 64 seconds of samples (about 5.9 MiB). The producer accepts partial writes, observes cancellation and publishes final samples together with end-of-stream. The last partial output block can include a zero tail. The completion flag is set only after the terminal state and drain. Empty or failed requests also terminate.

Offline here means an explicit audio-unit rendering mode. All synthesis works locally regardless of that flag. In explicit offline mode the request can start after first speech. An offline pull can wait for the producer. A five-second no-progress guard returns a padded remainder and records a stall without discarding future speech. Otherwise the render path never waits for data. Preparation on the request thread finishes at end of speech, 60 seconds of prepared material, capacity, cancellation or an eight-second safety budget. Short requests can return immediately on completion. Long requests may take longer to start. None of these budgets establishes a host deadline. Measured host mode and pacing remain essential. A non-offline host can still outrun the producer.

## What changed since build 11

The duration predictor exports its integer counts once per phrase. A pure Swift helper fills the same token-by-frame matrix directly. The audio-only caller skips unused timestamp work. A running GPU operation may continue through cancellation. Cancellation checks at the actor and model stages prevent subsequent work when cancellation is observed.

The producer measures quiet runs below -100 dBFS before writing any samples. At an outer request edge it keeps at least 100 ms of an existing longer near-silent margin and removes at most 100 ms per side. It never adds that minimum to a shorter margin. An initial explicit pause prevents opening trim. All-quiet or invalid phrases are exempt from trimming. Explicit pauses and internal quiet runs remain intact. A 48-frame (2 ms) smooth ramp applies at each exposed non-quiet phrase endpoint for buffers of at least 96 frames. No samples overlap. The render callback does no waveform processing. Gain, model weights, sample rate and playback speed remain unchanged.

Build 11 showed zero underrun padding, including at the reported paragraph transitions. These changes target generation latency and discontinuities. A pause introduced by host scheduling, an artefact inside a generated phrase or a downstream player glitch may persist. The eight-second wait remains a diagnostic case. Its cause has yet to be established. Keep the previous DMG, baseline tag and branch.

## Mac acceptance after separate build approval

Keep the built DMG, Toolchain.txt and Package.resolved when supplied. The audited ZIP contained no dependency lock. Review the resolved revisions before pinning future builds. Verify the revision printed by the host against the intended Git commit. Check a clean install, upgrade, delayed discovery, recheck, recovery and uninstall on a test installation. Use INSTALL.md. Preserve a known working installation until acceptance.

Compare cold and warm Daniel startup with 1-3 seconds. Check all 18 voices in Settings and audition each. Test 50, 100, 250, 500 and 1,000 words with selection and a multi-page cursor read. Listen through the transitions after "everyday language" and "final thesis draft". Check first and last words, pauses, punctuation, sentence order, stop during generation and instant restart. Repeat without network access with the app closed. Do not release if the gap persists, speech is dropped or startup regresses.

First take a baseline on 1.0.1. Repeat on the candidate with the same output device, speaking rate and document. Compare three starts after idle, three immediate starts, and a stop followed by restart. Record audible clicks, missing or repeated words, first sound, and the length of both previously problematic transitions. Check that shorter openings have not produced distracting mid-sentence breaks.

Run from the source root after a test, using Terminal as your normal user.

    /usr/bin/log show --last 10m --style compact --predicate 'subsystem == "com.kokorovoice.app.extension"' | python3 Validation/timing.py

The summary reads compact logs locally. On 1.0.2 it distinguishes replacement, cancellation, reset and deallocation. It reports leading and trailing quiet in raw frames, skip and drop counts, over-range and invalid samples, and the most recent observed stage when initial production exceeds three seconds. Missing log events can leave a trace incomplete. maxWaitMs measures the longest individual offline data wait. firstAudioMs measures delivery of a model frame to the renderer, which may itself be quiet. None of these measures sound at the speaker.

For full timing context use the original trace.

    /usr/bin/log show --last 5m --style compact --predicate 'subsystem == "com.kokorovoice.app.extension" OR subsystem == "com.kokorovoice.app"'

Use process, request and event times together. Progress messages omit document content. Compare primed, generated, drained and retired. A zero timestamp can mean the event has yet to occur. Render time is distinct from audible playback. A generated event alone does not establish completion.

- Divide padding and longestGap by 24,000 for total and longest unrequested silence in seconds. Require zero during normal acceptance runs. A 30-second shortage would add 720,000 frames.
- Compare pauses (intentional), quietFrames (longest quiet run within each model part), tail (terminal block fill), waits and stalls. Check produced equals consumed at a successful drain.
- If padding is zero, compare actual audible times with finalMs and the next request. Separate quiet model output, encoded pauses and host scheduling before changing buffer sizes. Never enable blocking merely because a host requests data rapidly.
