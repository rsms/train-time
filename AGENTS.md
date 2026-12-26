# Working on Train Time

Train Time is an endless isometric world of trains, cars and boats for iPad.
It runs unattended for hours. Keep touch responsive, traffic moving and memory
use bounded as the camera travels. Favour robustness over realism.

**Remove superseded, unreleased behaviour** with its callers, tests, docs and
constants in the same change. Leave no aliases, fallbacks or migration code
for it. Preserve user data.

## 1) Project overview

The [Xcode project](TrainTime.xcodeproj/project.pbxproj) has one iPad app
target, iOS 17 deployment and Swift 5 language mode. Xcode synchronizes the
[TrainTime](TrainTime/) directory. Add Swift files there. Indent with four spaces.

| Working on | Where to look |
|---|---|
| Full-screen app, single window, main-thread watchdog | [TrainTimeApp.swift](TrainTime/TrainTimeApp.swift), [Info.plist](Info.plist), [Watchdog.swift](TrainTime/Watchdog.swift) |
| SceneKit view, gestures, frame loop, frame rate and region streaming | [GameViewController.swift](TrainTime/GameViewController.swift) |
| Overview and chase camera poses | [Camera.swift](TrainTime/Camera.swift) |
| Light, shadow map, water, haze and clouds | [Stage.swift](TrainTime/Stage.swift) |
| Seeded terrain, road and rail networks, paths and crossings | [World.swift](TrainTime/World.swift), [Noise.swift](TrainTime/Noise.swift) |
| Region ownership, shared dimensions and spawn data | [Types.swift](TrainTime/Types.swift) |
| Region generation: terrain, tracks, roads, crossings and buildings | [RegionBuilder.swift](TrainTime/RegionBuilder.swift) |
| Farm, castle, fairground and other landmarks, and where they fit | [Landmarks.swift](TrainTime/Landmarks.swift) |
| Trees, crops, shores, town and roadside details | [Scenery.swift](TrainTime/Scenery.swift) |
| Coloured meshes; shared shapes, animals and people | [MeshBuilder.swift](TrainTime/MeshBuilder.swift), [Models.swift](TrainTime/Models.swift) |
| Cached vehicle models: trains; road, sea and air | [Vehicles.swift](TrainTime/Vehicles.swift), [SpecialVehicles.swift](TrainTime/SpecialVehicles.swift) |
| Traffic, signals, gates, steam, tap picking and cleanup | [Simulation.swift](TrainTime/Simulation.swift) |
| Aircraft | [Sky.swift](TrainTime/Sky.swift) |

Use `rg -n 'MARK:' TrainTime` to navigate the longer files. Trace a feature
across files with a symbol search such as `rg -n 'crossingStop|roadS|railS' TrainTime`.

## 2) Engineering principles

1. **KISS.** Write plain Swift. Prefer straight-line code, typed values,
   exhaustive switches and local error handling. Keep a one-off rule with
   the feature that needs it.
2. **YAGNI.** Give every new option or operation a caller in the same change.
   Add a layer only when two callers need it. Reject unsupported cases explicitly.
3. **DRY and the rule of three.** Extract a helper when the same stable pattern
   appears three times. Small local repetitions are fine. Give shared facts
   such as track gauge and crossing stop distance one definition in `Layout`.
4. **Fail fast.** Assert invariants at boundaries. Guard against invalid input,
   degenerate paths and non-finite values before they reach SceneKit. Give
   stalled vehicles a way to recover. Keep the watchdog crash deliberate and
   diagnostic.
5. **Measure changes to frame time, streaming and memory.** Compare before and
   after on the same device, OS, build configuration, seed, zoom and camera
   route. Use Instruments Time Profiler and Allocations. Report frame times,
   stalls and memory growth over repeated passes. The view runs at 60 fps while
   touched, gliding or swooping and at 30 fps otherwise, to save the battery.
   State budget changes explicitly and back speed claims with measurements.
6. **Apply [Tiger Style](https://github.com/tigerbeetle/tigerbeetle/blob/main/docs/TIGER_STYLE.md)
   to hot paths.** Bound loops, retries, queues and live object counts. Avoid
   recursion and repeated allocation in frame updates. Keep functions short,
   name units and explain limits. Pair each spawn or acquisition with cleanup.
7. **Compose a few simple parts.** For example, derive a crossing once in
   `World`. Use its position and directions for scenery and its path distances
   for traffic. Keep geometry and movement in agreement as either changes.

## 3) Agent workflow

1. Tell the person what you're doing before starting. Give brief progress
   updates and finish with a short, self-contained recap. Skip updates to
   another agent.
2. Read the affected code and its callers. State the intended behaviour and
   how you'll check it. Name the milestone if there is one. Keep the patch
   focused and each step buildable. Separate unrelated fixes.
3. Build and exercise changed behaviour before committing code. Fix failures
   before pushing. Add tests when the confidence justifies their upkeep.
   For generation checks, use fixed coordinates and `RegionBuilder.buildWithStats`.
   Update docs where facts changed. Retire completed plans and task notes
   after moving lasting decisions and measurements into permanent docs.
4. Serialize Git index writes. Check `git diff --cached` before committing.
   Keep builds, logs, dumps, traces and screenshots out of commits unless
   requested. Say what changed and why in the commit message.
5. In the PR, report checks, measurements and gaps. Link exact lines and
   request human review for changes to thread ownership, region ownership,
   kiosk behaviour or watchdog recovery. Attach comparable before/after
   screenshots for visual changes using the local user's `gh`. Include the
   chat title and URI on one line in the PR description.

   ```text
   Chat "<chat title>" `codex://threads/<thread-id>`
   ```

6. Diagram mechanisms in design docs and PRs with Mermaid. Use `#59;` for a
   semicolon in an edge label. When a whiteboard sketch helps, share it early,
   trace one example through the parts and label what passes between them.
   Keep it current and include it in the PR.
7. Follow the review procedure below for a branch or PR.

### Review

Review a branch from its merge base with the target branch, including local
edits. For a PR, use `gh pr view` to identify the base and head, fetch the
head and verify its commit ID in a detached worktree. Review the merge-base
diff. Remove the temporary worktree when done.

- **Find.** Trace the diff through callers. Check correctness at limits,
  deleted behaviour, ownership across threads and regions, resource bounds,
  tests, measurements and simpler ways to compose existing parts. Give a
  concrete input, consequence and `file:line` for each finding.
- **Refute.** Try to disprove each finding. Trace guards, locks and cleanup
  paths. Run a focused check where possible. Drop disproved claims. Report
  both passes, surviving findings by severity, evidence and unchecked areas.
  Distinguish confirmed issues from plausible ones and name the uncertainty.
- **Reviewer.** Leave the code alone. Return a branch review to the requester.
  On another author's PR, post a comment review pinned to the reviewed head
  with inline findings. Prefix comments with `[review-bot]`. Leave approval
  to the person.
- **Author.** For your own code PR or a requested review of your branch,
  have a fresh independent agent run both passes on the committed head.
  Give it the base, head, scope and acceptance criteria. Wait for its report.
  Check each finding, fix supported issues in scope, rebuild, exercise the
  fixes and repeat on the new head until nothing actionable remains.
  Record the head, reviewer, outcomes and gaps in the PR. If independent
  review is unavailable, report the blocker and leave review incomplete.
  Skip automatic review only for docs or wholly mechanical changes and say why.
- **Threads and labels.** Check open threads after each push and before
  marking ready. Reply with the fix and checks or evidence for rejection,
  using `[review-bot-reply]`, and resolve each addressed thread in the same
  round. Leave outstanding issues open. Use at most one status label where
  configured. Use `IN REVIEW` during review and `ISSUES` for open findings.
  A reviewer who finds nothing restores the previous status. The author sets
  `READY` when review is complete and no threads remain, or on opening a
  docs-only PR.

## 4) Build and run

In Xcode, open `TrainTime.xcodeproj`, select the `TrainTime` scheme and an
iPad destination, then run with ⌘R. For a command-line build with Swift
warnings as errors, run from the repository root in one shell.

```sh
dd=$(mktemp -d "${TMPDIR:-/tmp}/traintime.XXXXXX")
xcodebuild -project TrainTime.xcodeproj -scheme TrainTime -configuration Debug \
    -destination 'generic/platform=iOS Simulator' -derivedDataPath "$dd" \
    SWIFT_TREAT_WARNINGS_AS_ERRORS=YES build
xcrun simctl list devices available
```

Choose an iPad from the list, preferably one that has completed first boot.
Substitute its UDID below. These commands launch the app without bringing
Simulator to the front.

```sh
udid='<iPad UDID>'
xcrun simctl bootstatus "$udid" -b
xcrun simctl install "$udid" "$dd/Build/Products/Debug-iphonesimulator/TrainTime.app"
xcrun simctl launch --terminate-running-process "$udid" app.traintime.TrainTime
```

There is no test target. Check the first frame and moving traffic. Open
Simulator for gestures. Pan far enough to unload regions, then return and
check for seams, missing scenery or duplicate gates. Pinch around a landmark
and tap the landscape to glide. Tap a train, car, boat and aircraft to ride
along; drag to look round, pinch to move closer, tap another vehicle to switch
and tap anything else to return. A ride ends by itself after ten minutes
without a touch. Follow a train through a tunnel. Exercise the
changed behaviour on an iPad when available, especially for touch, sustained
performance and Guided Access.

Capture a frame with `xcrun simctl io "$udid" screenshot "$dd/train.png"`.
For a watchdog test only, prefix the Debug launch command with
`SIMCTL_CHILD_TRAINTIME_HANG_TEST=1`. This deliberately blocks the main
thread. Check for the watchdog fatal error, then relaunch without the variable.

## 5) Code constraints

- Generate static scenery from region coordinates and `World.seed`, independent
  of build order. Each region owns its west and south road edges and east and
  north rail links. Check both sides of seams, including negative coordinates.
- Use `V2` for ground coordinates (x, z). In 3D, +Y is up and vehicle-local
  +Z is forward. Reuse cached geometry and batch static scenery with `MeshBuilder`.
- Put solid scenery in `Gen.mb`, flat things in `ground` and things too small
  to see from high up in `tiny`. Only `mb` casts shadows; `tiny` is hidden when
  zoomed out. Landmarks level the ground, so place them before the terrain.
- Anything one can ride along with is a `Vehicle`. Set `gone` when it leaves
  the world so that the camera lets go. Taps pick by projected distance.
- Trains enter only free blocks. Never force one in, however long it waits.
- UIKit handles gestures on the main thread. Hand camera state and taps to
  the render thread under `lock`. Build regions independently, pass completed
  `RegionData` through the inbox under `inboxLock` and release locks before
  scene updates. The render thread owns live simulation state.
- Pair region attachment and removal with `Simulation.addRegion` and
  `removeRegion`. Discard stale builds. Clamp frame deltas to 0–50 ms.
  Attach all ready regions when the loaded set is empty, then at most two
  per frame. Measure before changing these limits.
