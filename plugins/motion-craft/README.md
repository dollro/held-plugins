# motion-craft

Launch films from the same story as the keynote. motion-craft reads story-craft's reviewed `narrative.md` and a `brand-lock.md`, directs each film cut (film-60, teaser-20) beat by beat, builds it in HyperFrames, and exports one clip per beat so deck-craft can play the film's moments on the matching slides.

For photoreal AI commercials (brand, story, physical product, or SaaS spots with real UI on screen), `spot-director` takes a different route: a grey Blender blockout directs camera and timing, Seedance generates the scenes, the real UI is composited onto blank displays, and the spot is finished in DaVinci Resolve.

## Modules

| Skill | Job | Output |
|-|-|-|
| `motion-director` | Gate on a PASS narrative; pick the cut and a style; 2-3 direction options as stills; look decisions; `STORYBOARD.md` with one frame per beat and a medium per role; motion spec; animated test; full build via HyperFrames; polish | `<cut>/STORYBOARD.md`, `motion-spec.md`, `direction.md`, renders |
| `shot-forge` | Generated footage for both directors: motion-director's `generated` frames (storyboard mode) or spot-director's blockout-directed generations (shotlist mode). Character sheets and reference stills, budget estimate and approval (per run for spots), 480p drafts before 1080p finals, prompts without UI, text or logos, generation via whichever video MCP is connected (Seedance profile included), critic loop that names the fault and its layer, take cap, take log | `shots.json`, `takes.md`, `critiques/`, clips |
| `spot-director` | Photoreal AI commercials and SaaS spots in ten gated phases: brief (from story-craft's `intake.md` / `narrative.md` when present), shotlist, UI render first, Blender blockout, look and references, generation through shot-forge (drafts, QA against the blockout, finals), screen replacement, finishing (conform, sound, loudness, AI label) | `brief.md`, `shotlist.yaml`, `look.yaml`, blockouts, `gen/`, `delivery/` |
| `motion-qa` | Review by a fresh reviewer, not the builder, for launch films and spots: render checks (codec, size, fps, black and frozen frames, loudness incl. broadcast, true peak), text reading time, continuity, end card, delivery per cut or format; for spots also AI label, screen composite, claims; fresh read against `narrative.md` or the brief; then the beat export for the deck | findings per beat or shot, `beats/Bxx.mp4` + `.jpg` and `clips.json` (in `renders/`, or `delivery/` for a spot) |

In Claude Code the skills are invoked as `/motion-craft:motion-director` and so on, or picked up from the request.

## How the three fit together

story-craft decides **what the story is**; deck-craft and motion-craft decide **what it becomes**. They share one contract, `narrative.md`, with numbered beats (`B01..Bn`) and named cuts, and one brand source, the design guide.

```
prfaq-vision-builder (optional: prfaq.md)
            │
            ▼
STORY-CRAFT   stock-take ─► intake.md
              narrative  ─► narrative.md   (beats B01..Bn, cuts keynote / film-60 / teaser-20)
              story-review ─► verdict PASS / REVISE in narrative.md
            │
            │   brand: design-guide.json ─► brand-lock.md  (deck-craft:deck-design-guide)
   ┌────────┴──────────────────────────┐
   ▼                                   ▼
DECK-CRAFT                          MOTION-CRAFT
deck-keynote: beat → slide type     motion-director: direction → look → STORYBOARD.md per cut
deck-craft: build / check / render    → motion spec → animated test → build (HyperFrames)
  video_slide(beat) ◄──────────────  motion-qa: render checks, fresh read,
                     clips.json        export renders/beats/Bxx.mp4 + clips.json
                                    shot-forge: character sheets, prompts, generation via
                                      a connected MCP, critic, take log, budget
```

| Step | Skill | Reads | Writes |
|-|-|-|-|
| 1 | story-craft:stock-take | prfaq.md, source docs | `intake.md` |
| 2 | story-craft:narrative | `intake.md` | `narrative.md` |
| 3 | story-craft:story-review | `narrative.md`, `intake.md` | `## Review` (PASS / REVISE) |
| 4 | deck-craft:deck-design-guide | slide master | `design-guide.json`, `brand-lock.md` |
| 5a | deck-craft:deck-keynote → deck-craft | `narrative.md` (cut keynote), `clips.json` | `storyboard.md`, `.pptx` |
| 5b | motion-craft:motion-director | `narrative.md` (film cuts), `brand-lock.md` | `<cut>/STORYBOARD.md`, motion spec, build |
| 5c | motion-craft:shot-forge | frames with `medium: generated` | `shots/shots.json`, takes, clips |
| 6 | motion-craft:motion-qa | renders, `narrative.md` (a spot: delivery files, `shotlist.yaml`) | `renders/beats/*`, `clips.json` (a spot: `delivery/`) |
| 7 | deck-craft (again) | `clips.json` | video slides on the matching beats |

Each plugin works alone: deck-craft keeps short inline story rules (and runs in the PowerPoint add-in), motion-craft needs a reviewed `narrative.md` but nothing else from deck-craft except an optional brand lock.

The worked example for the dummy product `atlas` (fictional company Acme) runs the whole chain: `story-craft/examples/atlas/` (intake, narrative, keynote storyboard), `motion-craft/examples/atlas/` (brand lock, film-60 storyboard, motion spec, shots), `deck-craft/skills/deck-craft/examples/atlas_keynote.py` (the deck, with the B02 and B12 clips).

## Dependencies

- **story-craft** (this marketplace): `narrative.md` with `Verdict: PASS` in its Review. motion-craft does not shape stories.
- **HyperFrames** plugin (build backend, Apache-2.0): install it as its own plugin and keep it current with `npx hyperframes skills update`. motion-director hands it `STORYBOARD.md` (format-compatible) and the assets; it is never vendored here. Needs Node 22+ and Chrome.
- **ffmpeg** and ffprobe for checks and the beat export.
- Python 3.9+ with PyYAML for the checkers.
- For generated footage: a connected video-generation MCP (any provider). Without one, shot-forge stops after the shot specs and budget; it never fakes clips.
- spot-director additionally: Blender 5.1+ with the official Blender MCP, the `thomas-blender-blockout` skill (optional; without it scenes are built with Blender Python), an image model and Seedance 2.5 access, DaVinci Resolve, Python with `opencv-python numpy` (screen insert and `scripts/qa_sheet.py`). Setup: `skills/spot-director/references/setup-debian.md`.
- Brand: `brand-lock.md` from deck-craft:deck-design-guide (`export_brand_lock.py`), or filled by hand from its template. HTML rendering needs the font files.

Without HyperFrames, motion-director stops after the storyboard and motion spec (a dry run) and says what is missing.

## Project layout

```
motion/                       next to narrative.md and intake.md
  brand-lock.md
  <cut>/                      one HyperFrames project per cut: STORYBOARD.md, SCRIPT.md, motion-spec.md, direction.md, build
  shots/                      shots.json, takes.md, characters/
  renders/<cut>.mp4           full film per cut
  renders/beats/<beat>.mp4    one clip per beat (+ .jpg poster)
  renders/clips.json          clip manifest for deck-craft:video_slide_from_clips
```

## Quick test

`<plugin>` stands for the plugin's folder (in this repository `plugins/<name>`, or the installed plugin's path). The atlas walkthrough in `plugins/story-craft/examples/atlas/README.md` spells out every path.

Run from the plugin folder (`examples/...` paths are relative to it); `<deck-craft>` is the deck-craft plugin folder.

```bash
pip install pyyaml
python <plugin>/skills/motion-director/scripts/check_storyboard.py examples/atlas/film-60/STORYBOARD.md
python <plugin>/scripts/validate_shots.py examples/atlas/shots/shots.json --storyboard examples/atlas/film-60/STORYBOARD.md
python <plugin>/scripts/validate_shots.py skills/spot-director/examples/gen/shots.json --shotlist skills/spot-director/examples/shotlist.yaml
python <plugin>/scripts/test_validate_shots.py
python <plugin>/skills/motion-qa/scripts/test_export_beats.py    # incl. spot delivery: --shotlist, tv loudness
# no HyperFrames render at hand: a labelled test-fixture film stands in for it
python <plugin>/skills/motion-qa/scripts/make_test_film.py examples/atlas --cut film-60 --size 1920x1080
python <plugin>/skills/motion-qa/scripts/render_checks.py examples/atlas/renders/film-60.mp4 --storyboard examples/atlas/film-60/STORYBOARD.md
python <plugin>/skills/motion-qa/scripts/export_beats.py examples/atlas --cut film-60     # renders/beats/*, renders/clips.json
python <deck-craft>/skills/deck-craft/examples/atlas_keynote.py examples/atlas/renders/clips.json   # deck plays B02 and B12
```

## Install

```bash
claude plugin install motion-craft@held-plugins   # Claude Code
omp plugin install motion-craft@held-plugins      # omp
```

## Sources and credits

- motion-director adapts the staged workflow, options rounds, motion spec and text-treatment ideas of video-director by Sally Slater (github.com/SallyRS/video-director, MIT), rewritten and condensed.
- shot-forge adapts ideas from Shotkit by WhyStrohm (github.com/whystrohm/shotkit, Apache-2.0; notice in `NOTICE`): the critique schema (reworked for video takes with per-criterion scores and a change-approach verdict), the critique rubric and the shot validator (rewritten as `validate_shots.py` with a no-UI word list and a storyboard cross-check). It also draws on video-director's guide to generated clips (MIT) and on Claude-AI-Video-Producer-Plugin by Daniel Rosehill (github.com/danielrosehill/Claude-AI-Video-Producer-Plugin, MIT): character definition, take log, budget estimate, model recommendation. All text rewritten.
- motion-qa adapts ideas from video-director (MIT): render check, fresh read, continuity sheets, sound balance, retiming, cutdowns. Its delivery and review checks follow the review role of HyperFrames (Apache-2.0); no HyperFrames files are copied. All text rewritten.
- `STORYBOARD.md` is format-compatible with HyperFrames (github.com/heygen-com/hyperframes, Apache-2.0), the build backend, used as a separate plugin and never vendored. Launch-film craft (real UI, the end card, tells of a generated film) is informed by its public guidance, restated in our own words.
- spot-director, and shot-forge's blockout prompting, image prompts and failure modes, build on the blockout workflow and published Seedance ads of Thomas Lundström: his `thomas-blender-blockout`, `image-prompt-helper` and `shotlist-director-thomas` skills (MIT) are dependencies, installed separately and never vendored.

License: MIT (see `LICENSE`); third-party notices in `NOTICE`.
