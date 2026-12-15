# Bulk issue triage

In a repository's **Issues** list (Mac, iPad and iPhone):

1. **Filter.** Choose Open, Closed or All. Type part of a title (case-insensitive, `#12` finds an issue number). Pick one or more **Labels**; an issue must have all chosen labels. **Clear Filters** resets title and labels and keeps the state.
2. **Sort.** Updated (default), Title, Label or Number, ascending or descending. Label order compares an issue's label names alphabetically; unlabelled issues come last; ties use the issue number.
3. **Select.** Turn on **Select** to show checkboxes. **Select All Matching** (⌘A on a Mac, unless you are typing in the filter field) selects everything the filter matches. The list first loads only the newest issues; when more exist on the server the bar says so and the button becomes **Load All and Select**. Changing a filter drops selections that are no longer shown, so a bulk change only ever touches what you see.
4. **Close or reopen.** **Close Selected** closes with the server's default reason when tapped; its menu offers the reasons GitHub records: *Completed* (`completed`), *Not planned* (`not_planned`) and *Duplicate* (`duplicate`, sent without a reference to the original issue). GitLab and Gitea record no reason, so the menu is a plain button. **Reopen Selected** reopens (GitHub: `state: open`, `state_reason: reopened`). Only selected issues that would change are touched; the confirmation lists the count, repository, reason and how many were left alone. Labels, assignees and other fields are never sent.
5. **Results.** A progress bar and **Stop** appear while it runs (up to four requests at once). The summary shows how many changed, failed (with the server's message, such as a missing permission) or were not attempted because of a rate limit or Stop. **Retry** sends only those that still need the change.

The single-issue Close Issue button uses the same reason menu. Pull requests are never listed. You need a signed-in account with write access.
