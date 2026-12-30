# BetterTextEdit website

GitHub Pages serves the checked-in files under `docs/` directly. Edit
`scripts/site/index.html.in` for the shared markup, English text and inline
Russian translations. Keep translatable text in a single text node. The
English strings are also the keys in `docs/languages.js`. Its three constants
must contain JSON literals. Keep the translation columns in `siteLocales`
order. Edit the localized search and sharing metadata in `pageInfo`.

Run from the repository root with Python 3 (standard library only):

    python3 scripts/site/build.py
    python3 scripts/site/build.py --check

The generator writes the English home page, nine localized index files and
`docs/sitemap.xml`. Rebuild after changes to the template, translations,
scripts, stylesheet or gallery. Keep generated pages together with their
assets. The application itself does not need to be built.

To preview the site, serve `docs/` with a local HTTP server. The root is
English. Language paths take precedence over browser preferences. Switching
language uses the History API so unsaved demo text stays in this tab.
A page reload discards demo text.

The optional browser regression check uses a Python environment with
Playwright and an existing Google Chrome installation:

    python3 scripts/site/check.py
    python3 scripts/site/check.py --screenshots /tmp/bettertextedit-site

It serves the site at a temporary loopback address under /BetterTextEdit/.
It uses isolated profiles, does not open off-site links and does not publish
anything. Before a release, check the OS and chip requirements, download URLs,
version, test data and measurement references against the release.
