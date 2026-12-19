# Take log: <project> · <cut>

<!-- takes.md next to shots.json (motion/shots/ or <spot>/gen/). Append one row per generation, the moment it returns, accepted or not.
     Never edit an earlier row; a re-judged take gets a new row with the same take number and a note.
     No API keys, tokens or signed URLs in this file. -->

Provider: <connected MCP> · model: <model id> · pricing checked: <YYYY-MM-DD>, <source>
Budget (intake.md or brief.md): <amount currency> · estimate approved by <user> on <YYYY-MM-DD>
Approval: <budget | per_run> · tiers: <draft 480p → final 1080p | final only>

## Budget estimate

Seconds per take = duration_s + 1 (storyboard mode, trim margin) or the blockout length (shotlist mode). Price per <second | clip | credit> = <price> (draft) / <price> (final). Each accepted draft adds one final run.

| Entry | Beat or shots | Generated s | Max takes | 1 take + final | Typical (2) + final | Cap (max takes) + final |
|---|---|---|---|---|---|---|
| <S01 or office> | <B02 or S01 S02 S06> | <6> | <3> | <cost> | <cost> | <cost> |
| Reference stills | – | – | – | <cost> | <cost> | <cost> |
| **Total** | | | | <low> | <typical> | <cap> |

Cap vs budget: <cap> of <budget> (<percent>). Stop and ask before a take that would pass the approved cap.

## Takes

Verdict: planned · accept · revise_prompt · change_approach (approach). Tier: draft · final. Prompt: the text if short, else `sha256:<first 12>` of prompts/<id>-t<take>.txt.

| Entry | Take | Tier | Provider | Model | Prompt | Params | Seed | Cost | Verdict | File |
|---|---|---|---|---|---|---|---|---|---|---|
| <S01> | <1> | <draft> | <provider> | <model> | <sha256:...> | <16:9, 6 s, 480p, ref: refs/x.png> | <seed or –> | <0.00 EUR> | <verdict> | <clips/S01-t1.mp4> |

## Spend

Spent so far: <sum of Cost> of the approved cap <cap>.
