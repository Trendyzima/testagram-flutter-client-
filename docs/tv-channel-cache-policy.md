# TV channel cache policy

This policy defines the client-side cache boundary for public Testagram TV channel metadata.

## Cacheable data

- Public channel identifiers and display names.
- Public artwork URLs and non-sensitive presentation metadata.
- Public channel descriptions and category labels.
- Server-provided update timestamps and cache hints.

## Non-cacheable data

- Authentication tokens, session state or private account information.
- Private media URLs, signed playback assertions or upload credentials.
- Authorization decisions, follower relationships or private channel membership.
- Provider refresh tokens or service credentials.

## Ownership

All channel reads and authorization decisions come from Main. The Flutter client may cache only public presentation metadata and must revalidate it using Main-provided freshness information. The cache is a presentation optimization and never becomes a source of truth.

The current helper remains a deterministic policy module; screen wiring and persistence are separate implementation tasks.
