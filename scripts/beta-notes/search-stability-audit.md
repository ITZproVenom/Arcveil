### Search & Discover
- Improved title matching, ranking, deduplication and delayed Xbox search results.
- Search supports localized Xbox links and valid product IDs, cancels obsolete requests and reduces memory pressure.
- Catalogue refreshes preserve existing results and update the search index in batches.

### Gameplay & controllers
- Corrected digital button values and extended controller detection; improved combined physical and touch input handling.
- Improved reconnect retries, queue freshness, session timing and WebView callback isolation.
- Updated the pinned Better xCloud cache and connection handling.

### Reliability & performance
- Improved clip finalization, recording recovery and error handling.
- Reduced artwork cache pressure and improved network probe recovery and stale-result isolation.
- Preserved archived playtime and improved sign-out and Spotlight cleanup.

### Privacy & release integrity
- Expanded credential redaction in diagnostic logs and improved log deletion.
- Added regression coverage for search, product IDs, redaction and release asset replacement.
- Beta publishing stages replacement IPA assets before removing the previous asset and generates a fresh changelog for each build.

### Known limitations
- Physical-device gameplay, live Xbox catalogue results and Better xCloud compatibility on the modern Xbox site still require device testing.
