# Maktabati

A personal book reader for iPhone and iPad (iOS 17+): PDF, EPUB and TXT, in Arabic.

- `build.yml` builds the unsigned IPA on every push and puts it in Releases.
- `check.yml` (run by hand) opens the app in a simulator with `Samples/` and takes pictures of it.
- A scanned PDF gets its text from a `.txt` file of the same name, with `===== صفحة N =====` before each page.
- No books and no personal details go in this repo. Fonts are under the SIL Open Font License.
