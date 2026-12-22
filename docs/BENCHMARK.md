# Benchmark and hardware acceptance

Do the functional checks first. Everything here needs the computer described in `machine.json`, on its charger, signed in locally.

## 1. Functional acceptance

```powershell
$w = '.\PSPerformanceProfile.ps1'
pwsh -NoProfile -File $w Status -Json > before.json
pwsh -NoProfile -File $w Install; pwsh -NoProfile -File $w Install
1..10 | % { pwsh -NoProfile -File $w Performance; pwsh -NoProfile -File $w Performance; pwsh -NoProfile -File $w Restore }
pwsh -NoProfile -File $w Performance
pwsh -NoProfile -File $w Verify -Json > parking-idle.json
pwsh -NoProfile -File $w Verify -Load -Json > parking-load.json
```

Then by hand, checking Status each time: restart while active; sleep and resume; unplug and reconnect; unplug during a switch; start Performance on battery (must refuse); change the mode in any vendor control utility; Restore on battery. Finish with Restore, Uninstall twice, and compare Status with `before.json`.

## 2. Configure the engine

The harness works with any command-line inference engine that prints its speed and output tokens. Copy `bench\config.example.json`, replace every `REPLACE`, and check each regular expression against real engine output. Keep the metric names; `decode` is the primary one. List the model and prompt under `hashFiles`. Optional: `expect` marks a run invalid when a metric is not near a known value, for example `"expect": { "units": { "value": 100, "tolerance": 5 } }`, and `isolationParked` sets the parked arm of the isolation comparison to your everyday parking values. Set the memory guards for your GPU.

To get `expectedSha256`, do one trusted launch, take the text your `tokens.regex` captures, trim it, collapse whitespace to single spaces, and hash it as UTF-8.

## 3. Inference series

Agree on the thresholds first; they are frozen into `schedule.json`: 16 pairs, mean at least 3%, lower bound above zero, 12 wins, both sessions positive.

```powershell
pwsh -NoProfile -File .\bench\bench.ps1 -Phase Schedule -ResultDir D:\bench\primary -Config .\my-config.json -Seed 20261221
pwsh -NoProfile -File .\bench\bench.ps1 -Phase Run -ResultDir D:\bench\primary -Session 1 -Notes "charger, vendor utility mode, cooling, display, background work"
pwsh -NoProfile -File .\bench\bench.ps1 -Phase Run -ResultDir D:\bench\primary -Session 2 -Notes "same text; differences are warned about"
pwsh -NoProfile -File .\bench\bench.ps1 -Phase Analyze -ResultDir D:\bench\primary
```

Runs use a temporary plan that is removed after each session, so uninstalling or not installing the permanent plan makes no difference; just do not start with Performance active. Running a session again repeats only pairs without a valid result, as a new logged attempt. If a session is killed, use `-Phase Recover`. Use `-Comparison isolation` with a separate `-ResultDir` for the neutral-overlay parking comparison.

A run stops the session on a token mismatch, a breached memory guard, missing guard data, or an unexpected power state. Guards are evaluated after each launch, from 100 ms NVIDIA and 1 s Windows samples.

## 4. Gaming

Capture frame times with a tool that exports a `MsBetweenPresents` or `FrameTime` column. Switch profiles with the shortcuts, in the scheduled order.

```powershell
pwsh -NoProfile -File .\bench\bench.ps1 -Phase GamingSchedule -ResultDir D:\bench\games\title -Seed 7 -Pairs 10
pwsh -NoProfile -File .\bench\bench.ps1 -Phase GamingAnalyze -ResultDir D:\bench\games\title
```

Name the files as listed in `schedule.json`. Record temperatures and power separately; the analysis covers average FPS, 1% lows, p99 frame time and stutters. A title is recommended only if the average-FPS interval is above zero, 1% lows do not clearly fall, and mean p99 frame time rises by no more than 2%.
