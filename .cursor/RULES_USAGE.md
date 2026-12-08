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

## Notes

- Sticky `Verdict: APPROVED|FLAGGED` + 1–2 bullets. Rule: `.cursor/rules/code-review.mdc`.
