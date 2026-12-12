# How to write an issue for a finding

This guide is for the person or agent who writes `formal/issues/F<n>.md`.
One file is one GitHub issue on the fork `szihs/slang`. The reader is a compiler
maintainer who did not see the work and wants to understand the defect fast.

Each issue teaches before it reports. It has the structure of the
`explain-diff-html` skill, changed for GitHub (Markdown, Mermaid diagrams,
`<details>` blocks, no inline CSS, SVG or script): Background, then the
intuition with a diagram that holds example data, then the reproduction, then
the code. The text is ASD-STE100 Simplified Technical English.

`formal/issues/F123.md` is the reference example. Read it before you write.

## File format

```
title: [F<n>] <one sentence, no period, at most 110 characters>
labels: bug, lean-verify            (or: documentation, lean-verify)
type: <one of the types below>
repro: <path under formal/repro/, one line for each file or folder you use>
---
<issue body>
```

Types: `compile does not stop`, `compiler crash`, `incorrect result at run time`,
`incorrect generated code`, `incorrect code is accepted`, `correct code is rejected`,
`incorrect or missing diagnostic`, `documents and compiler differ`, `test defect`,
`performance`. Use the label `documentation` only for the type
`documents and compiler differ` when the compiler is correct and the document is not.

## Body, in this order

1. First line: `**Finding <n>.** Type: <type>. Upstream issue: <see below>.`
2. `## Summary`: 2 to 5 sentences. What occurs. What must occur. Why it is important.
3. `## Background`: the language feature, in 3 to 6 sentences, for a reader who does
   not use it daily. Then one `<details><summary>More background (optional)</summary>`
   block with the compiler internals that the explanation uses. Put an empty line
   after `</summary>` and before `</details>`.
4. `## What occurs`: the explanation with example data. At least one Mermaid diagram.
   Show the expected path and the actual path, with the values of the example in the
   labels. Then one short paragraph that tells what the diagram shows.
5. `## Reproduction`: the source, the commands, and a table
   `| Command | Expected result | Actual result |`. If a control exists (a small
   change that gives the correct result), give it. It shows the boundary of the defect.
6. `## Cause in the compiler` (for a document finding: `## Where the documents and the
compiler differ`): file, function, and a short code extract in a `cpp` block. Say
   only what you read in the source. If the cause is not known, say so and give the
   last correct step and the first incorrect step. A possible correction is welcome
   if it is small and you are sure. Label it as a possibility.
7. `## Evidence`: a table `| Build | Result |` with one row for each build in
   `formal/issues/builds.json`. Use only results from `formal/issues/latest/` (the
   re-run on the latest build). Do not copy old results.
8. `## Related information`: upstream issues, the document lines, the other findings
   with the same cause, and one sentence on how the defect was found.
9. The quiz: `<details><summary>Quiz: three questions</summary>`, empty line, three
   numbered questions, each with options `- A.`, `- B.`, `- C.` (indented list
   items) and a nested `<details><summary>Answer</summary>` that starts with
   `**B.**` and one sentence of reason. Get the letters of the correct answers
   from `python3 -I formal/tools/issue_lint.py --quiz-positions <n>` and put each
   correct option at that letter. The questions test if the reader understood the
   defect. They are not trick questions.
10. Last line: `AI assistance: an AI assistant wrote this text and ran the reproduction on the builds in the Evidence table.`

## Rules for links and private text

- Write an upstream issue as `` `shader-slang/slang#12362` `` in backticks. Do not
  write a link and do not write a bare `#12362`. A link or a bare reference makes
  GitHub add a note on the upstream issue, or point to an issue of the fork.
- Do not write `@name` outside a code block.
- Do not write local paths, machine names, user names, the words of this project
  (`formal/`, the plan file, agent names), or anything that is not public.
  The issue must be complete without them: give the full source in the issue.
- Commands use bare tool names: `slangc`, `slangi`, `slang-test`, `dxc`, `spirv-val`.
- The source in a `slang` block must be equal to the saved file under
  `formal/repro/`, without its first comment lines. Write `File `name.slang`:` on
  the line before the block. For a long file, write `Extract of file `name.slang`:`
  and give the lines that are necessary, and put the full file in a `<details>` block
  with `File `name.slang`:` before it.

## Diagram rules (Mermaid)

- First line `flowchart TD`, `flowchart LR` or `sequenceDiagram`.
- Put each label in double quotes: `a1["handler = clause EA"]`, `q{"EA = EC ?"}`.
- Edge labels: `a -- "no" --> b`. Do not use `|text|`.
- Do not use these characters in a label: `< > { } | # ; [ ] \` and the backtick.
- Use two diagram families only: (1) a data flow through the compiler steps
  (source, parser, check, IR, pass, target code) with the incorrect step marked
  `:::bad` and `classDef bad fill:#ffd6d6,stroke:#cc0000`, and (2) expected against
  actual, as two `subgraph` blocks or as a sequence diagram for an order of events.
- Keep a diagram below 25 lines. Put real values from the example in the labels.

## ASD-STE100 rules that apply here

Sentences

- A sentence that describes has at most 25 words. An instruction has at most 20.
- One topic for each sentence. One instruction for each sentence.
- A paragraph has at most 6 sentences and one topic. Start with the topic sentence.
- Use a vertical list for three or more items.
- Do not use contractions. Do not use a semicolon. Do not use a long dash.

Verbs

- Use the active voice. Name the doer: "The parser puts the clauses in a chain."
- Use the simple present, the simple past, the simple future, and the imperative.
  Do not use "-ing" verb forms or "has/have + past participle".
- Write an instruction as a command: "Compile the file." If there is a condition,
  put it first: "If the build is a debug build, set `SLANG_ASSERT`."

Words

- Use one word for one thing. If you call it a "clause", do not call it a "handler"
  later, unless the source uses that name and you say so.
- A technical name is permitted: a keyword, a type, a function, a file, a tool, a
  compiler step (parser, semantic check, IR, lowering step, SPIR-V), an error text.
  Put code words in backticks.
- A group of nouns has at most three words.
- Use the articles "the", "a", "an".
- Words to replace (the list is partial; the full STE dictionary is not available
  here): should → must. may, might, could → can. which → that. since, as (reason) →
  because. once → when, after. via → through. utilize → use. perform → do.
  ensure, verify → make sure. require, need → it is necessary, must. allow, enable →
  let. obtain → get. provide → give. indicate → show. however → but. therefore, thus
  → as a result. wrong → incorrect. happen → occur. whether → if. bug → defect.
  fix → correction, correct. crash → say what occurs (segmentation fault, assert,
  internal error). "issue" only for a GitHub issue. Do not use "just", "simply",
  "very", "actually".

Numbers and results

- Give the real value: "prints `1 2 20`", not "prints an incorrect value".
- Give the exit status when it is the symptom: "exit status 139 (segmentation fault)".

## Before you finish a draft

1. Run every command of the Reproduction section on the latest build and make sure
   that the table has the result you saw.
2. Run `python3 -I formal/tools/issue_lint.py formal/issues/F<n>.md`. Correct every
   ERROR. Read every WARN: rewrite the sentence, or keep it if the word is a
   technical name.
3. Read the Summary again as a person who knows nothing about the work. If a
   sentence needs knowledge that the Background does not give, add it.
