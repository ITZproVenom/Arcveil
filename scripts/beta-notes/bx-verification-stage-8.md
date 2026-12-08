### Better xCloud integration verification
- CI now downloads the official pinned upstream asset, verifies its SHA-256 and version, checks required API/DOM contracts, and parses the actual injection wrapper.
- The simulated regression suites remain in place. Real Xbox sign-in, stream launch, touch interaction and menu behavior still require an iPhone test.
