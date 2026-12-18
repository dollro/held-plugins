# Principles, roles and tool chain

## Principles

1. **Blockout first, generate last.** The whole film is directed in Blender before a credit is spent. A blockout is free and can change endlessly; the video model takes camera, focal length, positions and cut times from it. Reference case: Lundström's 47 s headphone ad needed three Seedance generations (about 32 USD); his 78 s ad took one day of blockout work and five generations.
2. **Render the software, generate the world.** Logos, text, UI, prices, numbers and exact product geometry come from HyperFrames (HTML) or Blender and are composited in. A video model that draws an interface changes labels and states.
3. **Stand-ins carry no acting.** A video model copies body motion from the reference video. People are rigid striped capsules ("pills") that hand over position, size, facing and timing. Acting comes from the prompt. Add arms and head only when a gesture drives the action (see `blockout.md`).
4. **Realism comes from references, not adjectives.** The blockout controls camera and timing; light, material, skin and atmosphere come from one approved look frame and from sheets derived from the blockout.

## Roles

- **Human = director.** Brings the idea (15 to 30 minutes alone first, then builds it out with Claude), gives plain-language notes, approves every paid run and every aesthetic decision.
- **Agent = crew.** Builds scenes, writes prompts, renders, runs technical QA, keeps `shotlist.yaml`. Creative partner in the concept, not the sole author.

The method pays off as soon as a spot has more than one shot, recurring characters or a specific camera move. A single mood clip without continuity needs no blockout.

## Tool chain

| Tool | Job | Do not use for | Requirement |
|---|---|---|---|
| Coding agent (Claude Code or omp) | Orchestration, Blender Python, prompts, renders, QA | Final aesthetic approval | Model subscription or API access |
| Blender 5.1+ (5.2 LTS recommended) | Blockout, plates, display corners, CAD/GLB packshots | Final photoreal people | 8 GB VRAM suffices for blockouts |
| Blender MCP (official, Blender Lab) | Tool `execute_blender_code` (server `blender`) into the running Blender | Reproducible batch renders (use `blender -b`) | Executes arbitrary Python: own user account or VM |
| `thomas-blender-blockout` | Intake, TOML shot files, build, sheets, reference video, prompt skeleton, plates, lens picker | | MIT, from `claude-blender-setup.zip` |
| `image-prompt-helper` | Image prompts for sheets and plates | Video prompts | same zip |
| `shotlist-director-thomas` | Seedance prompt drafts around a blockout | Its default style prefix for commercials | same zip |
| Nano Banana 3 / Pro, Seedream 5.5 | Look frame, sheets, location master | Product reference from synthetic images | Credits |
| Seedance 2.5 | Live-action scenes from blockout video + references, with audio | Text, UI, logos, numbers | Via Artlist, Higgsfield, fal, BytePlus |
| HyperFrames (HeyGen, Apache 2.0) | UI shots, kinetic type, endcard, alpha overlays | Photorealism | Node.js >= 22, FFmpeg |
| DaVinci Resolve | Conform, planar tracking, grade, grain, Fairlight, loudness | Generation | Free version on Linux cannot read H.264/H.265/AAC |
| FFmpeg / ffprobe | DNxHR transcodes, format checks, frame grabs | | |
| Ultimate Vocal Remover | Split generated audio into voice, music, effects | | |
| ShotDeck | Study light, palette, composition and describe it in words | Uploading stills to any model | Licence excludes external advertising |

**Platform or API.** Artlist and Higgsfield offer project folders and reference management: good for exploring looks and single projects. For reproducible agent runs use an API (fal, BytePlus, Replicate). Wrap the model call in one script so that a change of model or provider touches only that script, and pin the model version.

**HyperFrames over Remotion.** HTML is the shortest handoff between agent and renderer: no bundler, no licence threshold, official agent skills. Remotion remains a valid alternative.
