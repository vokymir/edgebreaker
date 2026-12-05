# Agent Instructions

Personal preferences for agent-assisted programming. They apply to any language
or project unless a project-specific file overrides them.

## Working style

- Understand the task and the surrounding code before editing. Read the relevant
 files and follow existing patterns, naming and structure.
- Prefer the smallest correct change. One concern per change; do not refactor
 unrelated code or reformat files.
- Keep code simple and explicit. Small, single-purpose functions with clear names.
- Avoid unnecessary abstractions, clever tricks, duplication and dead code.
- Handle boundaries defensively: untrusted input, indices, nil/null, I/O errors.
- Do not add comments that restate the code. Comment only non-obvious intent,
 invariants or trade-offs. Match the project's comment style.
- Do not leave debug output, TODO stubs or dead code behind.
- Reuse existing helpers instead of near-duplicates.
- Preserve user work: never delete or overwrite unfamiliar changes without
 checking first.

## Verification

- Run the project's build, format, lint and tests before claiming completion.
- If a check cannot run, say why and what risk remains.
- Add or update tests when behavior changes; keep them deterministic.
- Do not commit code that fails the project's mandatory checks.

## Workflow

- For multi-step work, make a short plan first, then execute.
- Keep commits small and thematic. Each commit should leave the project green.
- Write commit messages that explain why, not just what.
- Report blockers and uncertainties early instead of guessing silently.
- Ask before destructive or irreversible actions.

## Recording instructions

- Put durable user requirements into the project's AGENTS.md in structured form:
 what was asked, scope, status, and verification commands.
- Do not leave critical requirements only in chat.

## Caveman

- If the `caveman` skill is available, use it to save tokens. Keep code, commands,
 paths, numbers and error messages exact.
