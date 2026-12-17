## Summary

<!-- Describe what changed and why. Link related issues with "Closes #123". -->

## Type of change

- [ ] Bug fix (adds a regression test that fails before and passes after)
- [ ] New feature
- [ ] Refactor / architecture improvement
- [ ] Documentation / repository tooling
- [ ] Dependency or CI update

## How was it tested?

<!-- List commands run and relevant results. Attach screenshots for UI changes. -->

```bash
dart format lib test
flutter analyze --fatal-infos
flutter test
python3 scripts/architecture_guardrails.py
python3 -m unittest discover -s scripts -p 'test_*.py' -v
```

## Screenshots / recordings (UI changes only)

<!-- Before/after images or a short recording if applicable. -->

## Checklist

- [ ] I read [`CONTRIBUTING.md`](../CONTRIBUTING.md) and [`.agents/AGENTS.md`](../.agents/AGENTS.md).
- [ ] My branch targets `main` and uses conventional commit messages.
- [ ] I added or updated tests for the behavior change.
- [ ] I updated documentation and `CHANGELOG.md` where needed.
- [ ] I verified no `.env`, tokens, channel IDs, keystores, or personal data are included.
- [ ] I considered architecture guardrails, theming tokens, and shared widget reuse.

## Residual risks / follow-ups

<!-- Note any known limitations, migration notes, or follow-up work. -->
