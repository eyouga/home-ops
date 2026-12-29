---
name: renovate-round
description: Work through Renovate's open pull requests - read upstream, merge the routine ones one at a time, watch each rollout, and prepare the rest for the owner. Use when asked to do a Renovate round, handle the updates, or for "go <number>".
---

# A Renovate round

`scripts/renovate-merge.sh <pr> <app> [<comment file>]` does the mechanical part and
its header says what. This is the judgement around it.

## Sort by how far a failure spreads

| Lane | What | Who |
|---|---|---|
| Renovate's own | what `.github/renovate.json5` automerges | Renovate. Check that it rolled out |
| Routine | a patch, minor or digest that can break only its own app, CI green | merge it |
| Needs a go | majors; anything others depend on: Flux, Traefik, MetalLB, cert-manager, CNPG and Postgres images, app-template, Blocky, blackbox-exporter; an update that needs the owner's devices (Trilium) | prepare it, then ask. "go 52" merges it, watched the same way |
| Rung | drafts, `rung` | never merged. List them with their age |

`check-by-hand`: do the by-hand part on the branch first; then it's routine or not.

## The round

1. Fetch. Work in a worktree. The script refuses an unhealthy cluster: then merge
   nothing and say what's wrong.
2. For each routine one, security fixes first, at most five a round:
   - Read the notes of **every** release between the two versions, against this
     app's own `release.yaml` and `config/`. Look for what the container does at
     start (files it writes, users, ports), not only for "breaking".
   - Compare the digest with the registry's (`crane digest`, in the flake).
   - Record what the app holds (docs/operations.md names the script or command).
   - Write the comment: what was read and checked, in two or three lines. Public.
   - Run the script. Then check the app itself, against what was recorded.
3. **A failed rollout ends the round.** Nothing else merges that day.
   - The app's data didn't change (its own image is the same, or it holds none):
     `git revert` on `main`, through the pre-push hook, and check it again.
   - It may have: print `scripts/rollback.sh <app> --revert <sha>`'s plan, without
     `--yes`, and ask.
   - Say on the pull request what happened. Never close it.
4. Report: merged, waiting for a go (with a recommendation), stuck, and what wasn't
   checked.

A kind of update that has gone through several times without the notes changing
anything belongs in `renovate.json5` as an automerge rule: propose it.
