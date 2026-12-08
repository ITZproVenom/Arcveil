### Better xCloud initialization
- Verify the pinned userscript before starting the legacy player, and report a download or integrity failure rather than opening an unenhanced page silently.
- Match upstream's legacy site and sign-in callback scope; do not execute the userscript or write its preferences on unrelated origins.
