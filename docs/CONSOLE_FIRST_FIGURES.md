# Console-first figures — the practice

Written for any cloud. Nothing here is specific to AWS; the two scripts named
at the bottom work on PNGs and know nothing about a provider.

The short version: **a reader should be able to reproduce the lab from the
screenshots alone, without reading a single command.**

---

## 1. The console is the default, the CLI is the exception

Every setting a reader has to choose is shown as a console screenshot of the
screen where they choose it. Not a command that sets it, not a snippet of
infrastructure code — the form, with the fields visible.

Infrastructure code still builds the environment: the network, the machines,
the roles, the thing being tested. A reader can run that unchanged and it is
not what the lab is teaching.

The CLI appears only where the console has no surface at all. When it does,
**the caption says why**, in one sentence. Two examples from Week 30:

- a snapshot lock shorter than one day — the console only offers whole days,
  so the question can only be asked through the API
- a cooling-off window measured in seconds — no console screen shows it

If you cannot write that sentence, the figure should be a console figure.

## 2. Numbered callouts on every console figure

A screenshot shows the end state. It does not show a reader where to click.
Each figure carries numbered badges, 1, 2, 3, in the order the reader acts,
with an arrow from each badge to the control it marks.

Two rules, both learned the hard way:

- **A badge or its arrow must never cover text.** Not the text it points at,
  not anything else on the page. Place by looking at the pixels, not by
  guessing coordinates.
- **The arrow is part of the annotation.** A badge that sits in clean
  whitespace but drags its arrow across three lines of a form is worse than
  no arrow at all. Score the whole path.

The badge placement is chosen by reading the image: find the empty region,
check the arrow's path is also empty, and reject anything that is not. On a
dark figure — a terminal — the content is the *light* pixels, so the test
inverts. Getting that backwards makes every badge land on the text.

Each figure's callouts live in a small JSON file committed next to it, so a
figure can be re-annotated when the console moves a button:

```json
{
  "legend": [
    "what mark 1 means, in the reader's words",
    "what mark 2 means"
  ],
  "marks": [
    {"n": 1, "at": [587, 143], "arrow": "below"},
    {"n": 2, "at": [1245, 191], "arrow": "right"}
  ]
}
```

`at` is the point being pointed at, in image pixels from the top-left.
`arrow` names the side the badge sits on. Keep the original capture as
`NAME.raw.png` so annotation is repeatable after the environment is gone.

## 3. Plan the figures before deploying, and keep the order

Write the figure list before the environment exists: a numbered slot per
figure, what it shows, which source, and whether it goes in the post. A check
script reads that file and refuses teardown while a declared slot is missing.

**The numbering is the order a reader performs the steps, and some orders
cannot be swapped.** Week 30's clearest case: the unprotected delete has to be
photographed *before* the safety net is created, because once the rule exists
the same delete is caught and the original cannot be reproduced. A plan that
numbered them the other way would have been impossible to follow.

## 4. Every figure goes in the post, not only in the lab guide

This one was wrong for a while and worth stating plainly. If the console
screens are the teaching material, a post that shows five of twenty has
thrown away the lesson. The post carries all of them; the lab guide carries
all of them; the reader chooses which to read.

Any word-count or figure-count check has to allow for that. Count prose, not
figure captions — a caption belongs to its figure, which has its own limit,
and counting captions as prose quietly pushes an author toward fewer
screenshots.

## 5. Figures are real captures, redacted before they are saved

- Screenshots are taken from the live console, never mocked up or typeset.
- Account numbers, user names and anything credential-shaped are replaced
  before the file is written, and the whole frame is checked — header badges,
  breadcrumbs and nav chrome, not just the part the figure is about.
- Terminal figures run the commands twice: once with the output captured as
  text and scanned, and only if that scan is clean does a window open. Text
  can be searched; pixels cannot.
- The terminal's commands are echoed by the shell itself, from the command it
  is about to run, so what appears cannot differ from what ran. Commit the
  script next to the figure.

## 6. A note per figure, and a PDF from them

Keep a notes file with one entry per figure and three bullets:

- **What:** the screen, in a line
- **Why:** why the step exists
- **Worth knowing:** the thing a reader would otherwise miss

That file is the source for a single reference PDF — one page per figure, the
screenshot full width, the three bullets underneath. It is also where caption
text comes from, so captions and notes cannot drift apart.

## 7. Teardown and cost are console figures too

A teardown figure shows the console reporting nothing left, not the output of
a destroy command. Ask the service, do not trust the thing that just ran.

A teardown figure that admits what it could not remove is worth more than one
that quietly omits it.

Cost comes from the bill in the console, read after the usage days have
closed — never from a rate card, never from a price list.

---

## Scripts worth porting rather than rewriting

Both are cloud-neutral — they operate on PNG files and a JSON sidecar:

| Script | What it does |
|---|---|
| `scripts/screenshots/annotate.py` | Numbered badges and arrows, placed by reading the pixels. `--self-test` proves it refuses to cover text. |
| `scripts/make_figure_pdf.py` | Renders the notes file and the figures into one reference PDF, and reports any figure with no note or note with no figure. |

Capture itself is per-cloud, because each console authenticates differently.
Whatever captures the screenshot, keep the redaction inside it, so a figure
cannot be saved before it has been checked.
