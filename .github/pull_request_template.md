<!--
Title: one imperative sentence that says what this change does, for example
"Let Jellyfin delete media by mounting the library writable". It becomes the
commit message on squash merge, so write it for someone searching history in a
year.
Avoid vague titles such as "Fix bug", "Updates" or "Phase 1".
-->

## What

<!-- One or two sentences: what this change does, specifically. -->

## Why

<!--
The problem this solves and why this approach. Mention known shortcomings
and alternatives you rejected. Give enough context that a reader doesn't
need to open other links.
-->

## Testing

<!--
New or changed tests, and how you verified the change end to end. If no
test changed, say why.
-->

## Checklist

- [ ] The title is an imperative sentence that stands alone.
- [ ] The change does one self-contained thing. Refactoring is in its own
      pull request.
- [ ] Logic changes come with new or updated tests.
- [ ] The system still works if only this change is merged.
- [ ] I reread this description against the final diff before merging.
