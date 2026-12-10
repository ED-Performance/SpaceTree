# Security

SpaceTree only reads file names, sizes and dates, never file contents. It makes no network requests, collects no telemetry and changes nothing on disk unless you move items to the Trash yourself.

It does write two local files: the scan cache in `~/Library/Caches/app.spacetree.mac` (names, sizes and dates of every scanned item, unencrypted and readable by other processes of the same user) and `~/Library/Application Support/SpaceTree/widget.json` (names and sizes of the largest top-level folders, for the widget). Settings → General → Clear deletes both; with "Save Analyses" off, neither is written.

Please report vulnerabilities privately via GitHub's **Report a vulnerability** button (Security tab) rather than in a public issue.
