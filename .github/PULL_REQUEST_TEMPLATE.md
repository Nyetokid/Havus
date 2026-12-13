<!-- What changed and why, in a few sentences. Link related issues, e.g. "Closes #12". -->

## How to test

<!-- Steps to check the change. Leave this section out if they're obvious. -->

## Checklist

<!-- Delete the items that don't apply. -->

- [ ] `make test`, `make test-app` and `make build` pass on Apple silicon with macOS 26 or later <!-- version -->
- [ ] No secrets, certificates, Team IDs or personal data
- [ ] File removals go through `FileRemover` (no direct `FileManager.removeItem`/`trashItem` calls)
- [ ] New or changed cleanup rules come with evidence that they're safe, plus tests
- [ ] UI text is casual Indonesian ("kamu"), with English in `Localizable.xcstrings` (see the glossary in CONTRIBUTING.md)
- [ ] `CHANGELOG.md` explains what users will notice under "Unreleased" (see "Writing the changelog" in CONTRIBUTING.md)
- [ ] Docs match the implementation and distinguish unreleased changes from published behavior
- [ ] For UI changes, state which manual checks were run and which are still pending
