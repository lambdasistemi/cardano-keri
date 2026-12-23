# The release page is the version's changelog section

Issue: https://github.com/lambdasistemi/cardano-keri/issues/950

## Story

As a person updating `ckeri` from the release page, I want the page to say what changed, breaking changes first, so that I learn before I update what I have to do.

## Facts the change builds on

- The step "Create GitHub release" of `.github/workflows/release.yml` writes the page with `scripts/release/notes`, a list of commit subjects, in a checkout of one commit: the pages of 0.12.0, 0.13.0 and 0.13.1 hold one line.
- `scripts/release/extract-notes` prints the version's section of `CHANGELOG.md` and is called by nothing. It prints nothing and ends with status 0 when the section is missing.
- `scripts/release/test-tag-shape` already runs every step of the release workflows in a throwaway repository with a recording `gh`; it is a step of a hosted job.
- `scripts/release/changelog add` writes a heading with no entry for a release that holds only `build:` or `ci:` commits, and the planner tags any version whose section exists. A publication that stops on the tag cannot be repaired by a rerun.

## Requirements

- **page-is-the-section**: the text the workflow publishes, on creation and on edit of a release, is the version's section of `CHANGELOG.md`.
- **no-empty-page**: a version with no section, or with a section without an entry, stops the publication before a release is created, with one line that names the version.
- **refused-before-the-merge**: the hosted check also refuses the repository's own `CHANGELOG.md` when the version of the Cabal file has no section or no entry, so that a release pull request gets its entry before it is merged and tagged.
- **section-of-this-version-only**: the section of 0.1.4 is not taken for 0.14.0, nor 0.14.0 for 0.14.01: the version is matched whole.
- **checked-on-pull-requests**: a hosted check runs the workflow's own step and compares the text it hands to `gh` with the section. It fails on the workflow as it stands at 744c1f8f, on a page with a line more or less, and on a missing section.
- **one-notes-script**: `scripts/release/notes` goes, with its mentions, when nothing else uses it.
- **docs-follow**: the release page of the user guide says where the notes come from, if it says anything of them.

## Model position

Below the model: release machinery. No program code changes.

## Out of scope

The pages already published.
