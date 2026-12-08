### Better xCloud migration recovery
- Do not treat localized Xbox authentication routes as migration failures.
- Recognize only actual legacy home and product routes, and avoid reloading a game when migration already restored the requested title.
- Keep the upstream opt-out endpoint and single-attempt recovery limit.
