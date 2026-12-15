# Cursor rules — quick usage (homelab-k3s)

Shrek-style review for k3s YAML + Bash. **Free tooling only** (no paid LLM APIs / hosted AI review). Optional local LLM (Ollama) for personal Composer use only — not CI.

## Before review

1. **Hard LOC gate** (≤ 150 vs default branch) — required for `APPROVED`:

   ```sh
   ./scripts/check-diff-size.sh
   ```

   CI fails oversized PRs unless labeled `large-change-approved`.

2. **Mechanical CI** (`.github/workflows/review.yml`): shellcheck, yamllint, kubeconform + greps (plaintext Secrets, non-local `:latest`, missing `limits`). Sticky: `<!-- homelab-shrek-review -->`.

3. **Cursor layer** — five checklists in `@code-review.mdc` on top of CI:

   - `@git diff main..HEAD` · `@code-review.mdc` · one-sentence intent

## Merge gate (coding agents)

| Outcome | Action |
| --- | --- |
| Sticky + Composer **APPROVED**, `CI` green, and **not** an autonomy exception | **Merge** — do not ask Brian |
| Sticky or Composer **FLAGGED**, or review/CI error | **Escalate** to Brian — do not merge |
| Cluster-wide, networking, or secrets-infra diff (see `AGENTS.md`) | **Brian review required** even if APPROVED |
| Need to reseal / apply SealedSecrets | **Stop** — Brian only; never reseal or apply from an agent |

Mechanical sticky `APPROVED` means free gates passed; Composer five-checks are still required before merge.

## Notes

- Sticky `Verdict: APPROVED|FLAGGED` + 1–2 bullets. Rule: `.cursor/rules/code-review.mdc`.
