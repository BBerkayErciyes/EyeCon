# Git workflow

## Trunk and frozen refs

| Ref | Role |
|---|---|
| `main` | The trunk. Start every branch from it; every pull request targets it |
| `demo-nov9` (branch), `demo-v1` (tag) | Frozen demo snapshot. Never commit, merge, move or delete |
| `dev-next` | The old trunk, being retired. Do not start new branches from it. It is deleted once nobody works on it |
| `archive/*` (tags) | Snapshots of retired branches |

## Branches

Name: `<name>/<topic>`, for example `cem/tof-backoff`. Experiments: `<name>/spike-<topic>`.

```bash
git switch main
git pull --no-rebase
git switch -c <name>/<topic>
# work, commit
git push -u origin <name>/<topic>
```

One branch has one purpose and one owner. Do not push to, change or delete another person's branch without asking them.

## Commits

- Small and single-purpose. Messages in English: what changed, and why when it is not obvious.
- No `rebase`, no `--amend` of pushed commits, no `reset --hard`, no force push.
- Add files by name. Check `git status` and `git diff --stat` before pushing.

## Pull requests

1. Open the pull request on GitHub with `main` as the base.
2. Merge with **Create a merge commit** (not squash, not rebase).
3. The sprint master (Berkay) merges. Nobody pushes directly to `main` except the sprint master.
4. Delete the branch after the merge.

## Quality gate

Must pass before a merge:

```bash
cd mobile_app
dart format <the files you changed>     # never `dart format .`
flutter analyze
flutter test
flutter test --test-randomize-ordering-seed random
```

If firmware changed, build every project you touched:

```bash
pio run -d embedded_esp32/<project>
# if the `pio` launcher exits silently: python -m platformio run -d embedded_esp32/<project>
```

Do not weaken, skip or delete a test to make the gate pass. Say in the pull request what was **not** tried on a phone or board.

## Secret files

Never commit passwords, API keys, personal addresses or phone numbers.

| Local file (git-ignored) | Template (tracked) |
|---|---|
| `embedded_esp32/src/secrets.h` | `embedded_esp32/src/secrets.example.h` |
| `embedded_esp32/**/bench_secrets.h` | `bench_secrets.example.h` next to it |

Copy the template, then edit the copy. The Open Food Facts contact is not a secret: the project address is the default in the code, and `--dart-define=EYECON_CONTACT=<address>` is an optional override. Do not commit a personal address there.
If a secret is ever committed, tell the sprint master at once and change the secret; deleting the file in a later commit does not remove it from history.

## Conflicts

Bring `main` into your branch and resolve there, not on `main`:

```bash
git fetch origin
git merge origin/main
# edit the conflicted files, keep BOTH intentions
git add <files>
git commit
```

Then run the quality gate again. If you do not understand the other side of a conflict, stop and ask its author. `git merge --abort` returns to where you were. Do not take one side of a whole file just to finish.

## Retiring a branch

Only its owner (or the sprint master with the owner's agreement) deletes a branch. Tag it first:

```bash
git tag -a archive/<branch-with-dashes>-YYYY-MM-DD <branch> -m "why it is retired"
git push origin refs/tags/archive/<branch-with-dashes>-YYYY-MM-DD
git branch -d <branch>
git push origin --delete <branch>
```

To bring it back: `git switch -c <name>/<topic> archive/<tag>`.
