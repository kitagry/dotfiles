---
name: techtalk
description: Prepare a tech talk / lightning talk with the speaker, from the core message to a Google Slides deck. Interview the speaker (grill-me style) to decide what to say and the one message to land, write the talk structure as outline.md, wait for the speaker to edit it, then build the deck with pptxgenjs and publish it to Google Slides. Use for "techtalk", "LT", "発表の準備", "スライドを作りたい", "登壇", "発表のテーマを考えたい".
---

# techtalk

Four phases. Do them in order and do not skip ahead: the deck is the last and
cheapest part; the message is the part that decides whether the talk works.

Talk to the speaker in their language (the deck and outline follow the talk's
language, usually Japanese).

## Phase 1: Decide what to say (grill-me)

Follow the `grill-me` skill: work the design tree in rounds, number the
questions, give a recommended answer for each, and wait for answers.
Look up facts yourself (repos, past slides, docs) instead of asking.

The tree for a talk, roughly in dependency order:

1. **Format**: length (minutes), audience (internal / external, engineers or
   not), event. Length decides everything below: as a guide, 1 slide per
   30-60 seconds and 1 message per talk under 10 minutes.
2. **The one message**: the sentence the audience should remember tomorrow.
   This is the main goal of the interview. Push until it is
   - one sentence, a claim (not a topic: "kubectl の話" is a topic,
     "書き込みできるコマンドは名前で分かるようにする" is a claim),
   - something the speaker actually did or learned, and
   - small enough to support in the given time.
   Offer 2-3 candidate phrasings and let the speaker choose or rewrite.
3. **Evidence**: the concrete episode(s) that make the message believable
   (before/after, a failure, numbers, a screenshot). Ask for the specific scene;
   vague episodes make vague talks.
4. **Structure**: the flow that leads to the message (e.g. problem → why →
   solution → effect → message; or failure → cause → lesson). Cut anything that
   does not support the message, and say what you cut.
5. **Hook and ending**: the first 30 seconds and the last line.

Done when the frontier is empty and the speaker confirms the shared
understanding. If the theme turns out not to fit the time, say so and propose
narrowing it (or a different theme) instead of compressing.

## Phase 2: Write outline.md

Ask where the talk lives if it is not obvious from the context; default to
`slides/<theme>/outline.md` in the speaker's talks repo. Format:

```markdown
# <Title>

- 形式: <event> / <minutes> 分 / <audience>
- 一言でいうと: **<the one message>**

## 構成

| # | スライド | 秒 |
|---|---|---:|
| 0 | タイトル | 10 |
| 1 | ... | 40 |

---

## 1. <slide title>

**メッセージ: <what this slide must make the audience think>**

- material: facts, commands, screenshots (`img/<file>.png`), table rows
- (要エピソード) for anything the speaker still has to fill in
```

Rules:

- The time column must add up to the talk length.
- Every slide has a one-line message; the bullets are material, not a script.
- Mark gaps explicitly as `(要エピソード)` / `(要スクショ)` instead of
  inventing them.

## Phase 3: Let the speaker edit

Tell the speaker the path and stop. Do not build the deck yet. When they say
they are done, re-read outline.md, list what changed, and ask about any gap
markers that are still left. Repeat until the speaker says to build the deck.

## Phase 4: Build and publish the Google Slides deck

1. Set up the deck dir (the outline's directory) once: run `npm init -y`,
   then `npm i -D pptxgenjs` (as two separate commands), and add
   `node_modules/` and `deck.pptx` to `.gitignore` if the repo does not
   ignore them.
2. Copy `references/build-template.js` (in this skill's directory) to
   `<deck-dir>/build.js`. Fill `META`, then replace the sample slides with one
   block per outline row, using the slide patterns (`titleSlide`,
   `sectionSlide`, `messageSlide`, `bulletSlide`, `tableSlide`, `placeShot`,
   `summarySlide`; pass `summarySlide` a title in the talk's language). Write custom diagrams with the helpers when a pattern does
   not fit; keep the design tokens.
3. `node build.js` and check `deck.pptx` was generated. Keep text short: if a
   slide needs more than ~6 bullets, it is two slides or a cut.
4. Publish. This writes to Google Drive, so confirm with the speaker first
   (each time, on create and on update):

   ```bash
   <skill-dir>/scripts/publish.sh <deck-dir> "<title>" [<parent-folder-id>]
   ```

   - First run creates the file and saves its id to `<deck-dir>/.gslides_id`
     (commit it, so later runs update the same file and the URL is stable).
   - Later runs replace the content of the same file. The script aborts unless
     that file is a Google Slides file named `<title>`: if the deck dir was
     copied from another talk, delete `.gslides_id`; if the file was renamed in
     Drive, pass the new name. Edits made directly in
     Google Slides are lost on update, so tell the speaker to make changes in
     outline.md / build.js, or stop publishing once they start hand-editing.
   - The Drive folder is the caller's choice: if the speaker's instructions
     (e.g. CLAUDE.md) name a folder for talks, use it; otherwise ask, or omit it
     to create in My Drive root.
5. Report the Google Slides URL. When the speaker edits outline.md again, update
   build.js and publish again (after confirming).
