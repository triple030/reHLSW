# Golden data

Language-neutral acceptance cases used by the core and platform test suites.

Layout: `tests/golden/<area>/<case>/` with
- `case.json`: `{ "id", "area", "spec": "docs/spec/<file>.md#<section>", "what": "one line", "input": {...}, "expected": {...}, "source": "oracle|hand" }`
- binary inputs next to it (`*.bin` for packets, raw files as they come), named by `input`.

Rules:
- One case = one behavior. Keep cases small and readable, using real data where it matters (packets, lists, configs).
- Bounded: no case over 1 MB unless the spec is about size limits.
- Never include personal data, keys, or passwords. Anonymize addresses (documentation ranges 192.0.2.0/24, 198.51.100.0/24, 203.0.113.0/24) unless the case requires a public address.
- Expected values are exact, with any tolerances stated in the case.
