# Failure modes

Diagnose first, then change one thing in the right layer: staging and angles in the blockout, appearance in the reference image, acting, light and sound in the prompt.

## Contents
- Picture and identity
- Display and UI
- Motion and camera
- Prompt and platform
- Contradictions between sources and resolved defaults

## Picture and identity

| Symptom | Cause | Fix | Layer |
|---|---|---|---|
| Capsules, stripes or colour blocks in the picture | Rules block missing or too far down | Blocks 1 to 3 verbatim at the top; forbid every placeholder form | Prompt |
| Person changes face or clothes | Separate generations, several face images | Merge shots into one generation, one sheet, face image first | Prompt, shotlist |
| Two people swapped | Similar pill colours or wardrobe | Separate colours, wardrobe in pill colour | Blockout, image |
| Room changes between shots | Several location images | One location master from the grey plate | Image |
| Room looks like a catalogue | No traces of use | Name three concrete bits of disorder and who lives there | Image |
| Skin looks waxy | Retouch terms, "beautiful" | Ask for pores, fine hair, asymmetry | Image |
| Product changes shape or label | Synthetic product reference | Real photos or CAD only; packshot from Blender, logo as overlay | Image, pipeline |
| Look frame adds a component | Image model "improves" the design | Check silhouette against the blockout before generating | Image |
| Duplicate object (second mouse) | Ambiguous grey box | "exactly one ... never a second one"; reinterpret the box in the plate prompt | Image, prompt |
| Text or graphics float in the air | Model visualises "she reads" | "No graphics, bubbles or text float in the air" | Prompt |

## Display and UI

| Symptom | Cause | Fix | Layer |
|---|---|---|---|
| Text on the display | Only forbidden, not described | Describe the blank grey surface positively | Prompt |
| Display deforms | Camera move, shallow focus, too long | Tripod, f/8, 2 to 4 s | Blockout |
| UI drifts on the display | No features on the bezel | Check with `--grid`; new take with a clear bezel | Blockout |
| UI too small to read | Display below 40 % of frame width | Closer, longer lens | Blockout |
| UI distorted | Display not in the UI's aspect | Set display size to 16:9 in the blockout | Blockout |
| Green spill on hands | Green display | Neutral grey | Prompt |
| UI continuity error at the cut | Two separate UI files | One composition for both shots | UI |
| 9:16 unreadable | Cropped from 16:9 | Own camera and own UI composition | Pipeline |

## Motion and camera

| Symptom | Cause | Fix | Layer |
|---|---|---|---|
| Stiff motion | Model copies rigid figures | Describe behaviour per person; add arms where a gesture matters | Prompt, blockout |
| Everyone moves in sync | No individual rhythm | "each at their own pace" per person | Prompt |
| Flying figure looks like a plank | Pill shape read as pose | Asymmetric limbs, knees bent unevenly, "like a swimmer", capsule is only a marker | Prompt |
| Sluggish start | Camera or vehicle starts at rest | Moving shots move on frame 1 | Blockout |
| Camera ignores blockout | Prompt tells a different path | Only name the move | Prompt |
| Stiff draft, poor angles | Cameras in the blockout | Change cameras in Blender, rewrite the prompt | Blockout |
| Unrealistic vehicles | Every key hand-timed | Route only, time story beats, let the driver model drive | Blockout |
| Light jumps between shots | Direction given relative to the frame | Anchor light to the person | Prompt |

## Prompt and platform

| Symptom | Cause | Fix | Layer |
|---|---|---|---|
| Extra or missing shots | Model counts cuts freely | "exactly N shots ... each one cuts where @Video1 cuts" | Prompt |
| Music despite the ban | Short "no music" | Full negative list as CRITICAL | Prompt |
| Request rejected | Sounds like an edit of Video 1 | "New live-action shot" | Prompt |
| Wrong person in the wrong place | References reordered | Check tags against upload order | Upload |
| Acting differs between takes | Model variance | Same prompt twice, keep the better take | Generation |
| Resolve shows no picture on Linux | Free version cannot read H.264 | Convert to DNxHR | Finishing |
| Long chat makes poor decisions | Context too large | Master session plus one side session per generation | Working method |

## Contradictions between sources and resolved defaults

- **Figures:** the blockout skill uses rigid pills so no wrong gestures are copied; the same author's later post recommends heads, arms and legs because rigid figures cause stiff motion. Default: pills for calm shots, arms and head once a gesture drives the action.
- **Number of references:** a vendor guide says 8 to 12; creator examples use one sheet per person and place. Default: as few as possible, 3 to 6 for a SaaS spot, max 12.
- **Depth of field:** the blockout skill defaults to f/2.8; unsuitable for display shots (use f/8).
- **Bridge-shot camera:** an earlier plan pushed in toward the display and relied on planar tracking. Default now: locked camera, push added in the edit, because a lost track costs a generation.
- **Order:** UI is built before the blockout, because it fixes display aspect and start state.
