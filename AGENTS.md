# Rules for agents

These rules are for every coding agent that works on Zerg: Claude, Codex, Grok and any other. This file is the only
place for them. `CLAUDE.md` only imports it, so change this file and never add a rule there.

## Read first

| File                                         | What it tells                                    |
| -------------------------------------------- | ------------------------------------------------ |
| [README.md](README.md)                       | what Zerg is, and how to start                   |
| [GRAMMAR](GRAMMAR)                           | the syntax                                       |
| [docs/language.md](docs/language.md)         | what a program means, and the standard library   |
| [docs/errors.md](docs/errors.md)             | every error message, and which one comes first   |
| [docs/architecture.md](docs/architecture.md) | how the compilers work                           |
| [docs/testing.md](docs/testing.md)           | what `make test` runs, and how a test is written |
| [docs/c-contract.md](docs/c-contract.md)     | the C that the compiler and the runtime may use  |
| [.cardout.yaml](.cardout.yaml)               | how a card of the CardOut board is worked on     |

## Never

- Never push to `main`. Merge a pull request only through CardOut, when every check passes. Never merge with `--admin`,
  or in any other way around a check.
- Never add the label `design-approved`. Only a person adds it.
- Never weaken, skip or delete a check or a test to make it pass.
- Never edit what `make record` writes by hand.
- Never commit a secret, or a file that is not part of the change. Leave the untracked files of the user alone.

## Work on a change

1. Start a branch from `main`, named after the type of the change, such as `feat/f-string`.
   A worktree, also one of a sub-agent, goes into the folder of your tool in this repository:
   `.claude/worktrees/<name>`, `.grok/worktrees/<name>` or `.codex/worktrees/<name>`. Never put it outside of it.
2. Run `git submodule update --init`. Without `testdata`, `make test` skips the tests written in Zerg and still passes.
   It is a private repository: when you cannot read it, say that these tests did not run.
3. Define the spec in `docs/` first, before any code. Keep it compact, and only about what you are doing: the happy path
   comes first, and edge cases are left out.
4. Make the smallest change that does the spec, with its tests.
5. Run `make test` before you say that it is done. Report what failed or was skipped as it is.
6. Review the whole diff and reorganize the commits, before you push or open a pull request. Do either only when you are
   asked to.
7. When the CI fails, put the fix into the commit that it belongs to, with `git commit --fixup` and a rebase, and push the
   branch with `--force-with-lease`.
8. Reorganize the commits once more before the pull request is merged, so each one is a whole step.

## A change to the language

A person decides the language: `GRAMMAR`, `docs/language.md` and `editors/vim`. A pull request that changes one of them
waits for that person. Open it, never merge it, and block its card with the cause `proposal`. The `design-gate` check
fails until the person adds the label `design-approved`.

## What changes together

| When you change                            | Also change                                                       |
| ------------------------------------------ | ----------------------------------------------------------------- |
| the syntax                                 | `GRAMMAR` (it stays LL(1)), `docs/`, `editors/vim` and the tests  |
| `src/compiler`, to use a new form          | `src/bootstrap`, since `zerg0` has to read it                     |
| an error message                           | its `why`, a test that shows it, and its line in `docs/errors.md` |
| a rule that the compiler refuses           | its code, and the file of the code in `src/compiler/explain`      |
| a message, or a program in `testdata/run/` | the cuts, with `make record`; read their diff                     |
| the C functions that the runtime uses      | the tables of both languages of `docs/c-contract.md`              |
| a document with a `.zh-TW.md` beside it    | the other language, in the same change                            |

A test in `testdata` changes in that repository first, on a branch with a pull request of its own. Then a `test(...)`
commit here moves the submodule to it.

A new sugar has to meet [the three conditions](docs/language.md#a-new-sugar) first.

## Style

- Zerg has one way to do a thing. Follow the code around the change, and add no second way.
- Code, comments, documents and commits are in English, in short and plain sentences. Only a `.zh-TW.md` is in
  Traditional Chinese. Answer the user in the language that they use.
- A line of a document has at most 120 characters, also in a table. The `pre-commit` hooks check the format.
- A new source file starts with its SPDX line. [LICENSE](LICENSE) tells which license a path has.

## Commits

```text
<type>(<scope>): <subject>

    What happens now, and why.

Refs: #<issue>, CO-<REPO-HASH>-<ID>
```

- The type is `feat`, `fix`, `docs`, `test`, `perf`, `build`, `ci`, `style` or `refactor`.
- `Refs` names the related GitHub issue, CardOut card, or both. Never make one up: when you know of none, ask.
- Never add `Co-authored-by`, also when your own tool tells you to.
